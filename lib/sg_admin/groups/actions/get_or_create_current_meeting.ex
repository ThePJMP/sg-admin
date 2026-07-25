defmodule SgAdmin.Groups.Actions.GetOrCreateCurrentMeeting do
  @moduledoc """
  Implementation for `SgAdmin.Groups.Meeting.get_or_create_current`: finds
  the `Meeting` for the given group's current ISO calendar week
  (Monday-Sunday), creating it if it doesn't exist yet. Pass `week_date` to
  target an arbitrary week instead (any date within it — it's normalized via
  `Date.beginning_of_week/1`), which is how one-off (non-recurring) meetings
  for past or future weeks are viewed/created from `AttendanceLive`.

  If the group is already attached (via `MeetingAttendanceGroup`) to another
  group's meeting for this week — e.g. a mentor-discipleship group attached
  to the organization-wide Culto — that shared meeting is returned instead,
  so the mentor's own attendance page reads/writes the same `Meeting` the
  organizer set up, rather than spawning an independent one for their group.
  """
  use Ash.Resource.Actions.Implementation
  require Ash.Query

  @impl true
  def run(input, _opts, context) do
    group_id = Ash.ActionInput.get_argument(input, :group_id)

    week_date =
      case Ash.ActionInput.get_argument(input, :week_date) do
        nil -> Date.beginning_of_week(Date.utc_today())
        date -> Date.beginning_of_week(date)
      end

    case attached_meeting(group_id, week_date, context) do
      {:ok, meeting} when not is_nil(meeting) ->
        {:ok, meeting}

      {:ok, nil} ->
        get_or_create_own_meeting(group_id, week_date, context)

      {:error, error} ->
        {:error, error}
    end
  end

  @doc """
  Looks up (without creating) the `Meeting` a group would read/write for
  `week_date` — either a shared meeting it's attached to via
  `MeetingAttendanceGroup`, or its own. Returns `nil` if neither exists yet.
  Used by `AttendanceLive` to show an empty state for weeks with no meeting,
  instead of silently auto-creating one for every date visited.
  """
  def find(group_id, week_date, actor, authorize? \\ true) do
    context = %{actor: actor, authorize?: authorize?}

    case attached_meeting(group_id, week_date, context) do
      {:ok, meeting} when not is_nil(meeting) ->
        meeting

      {:ok, nil} ->
        SgAdmin.Groups.Meeting
        |> Ash.Query.filter(group_id == ^group_id and week_date == ^week_date)
        |> Ash.read_one!(actor: actor, authorize?: authorize?)

      {:error, error} ->
        raise error
    end
  end

  defp attached_meeting(group_id, week_date, context) do
    SgAdmin.Groups.MeetingAttendanceGroup
    |> Ash.Query.filter(group_id == ^group_id)
    |> Ash.Query.filter(meeting.week_date == ^week_date)
    |> Ash.Query.load(:meeting)
    |> Ash.read_one(actor: context.actor, authorize?: context.authorize?)
    |> case do
      {:ok, nil} -> {:ok, nil}
      {:ok, %{meeting: meeting}} -> {:ok, meeting}
      {:error, error} -> {:error, error}
    end
  end

  defp get_or_create_own_meeting(group_id, week_date, context) do
    SgAdmin.Groups.Meeting
    |> Ash.Query.filter(group_id == ^group_id and week_date == ^week_date)
    |> Ash.read_one(actor: context.actor, authorize?: context.authorize?)
    |> case do
      {:ok, nil} ->
        SgAdmin.Groups.Meeting
        |> Ash.Changeset.for_create(:create, %{group_id: group_id, week_date: week_date},
          actor: context.actor,
          authorize?: context.authorize?
        )
        |> Ash.create()

      {:ok, meeting} ->
        {:ok, meeting}

      {:error, error} ->
        {:error, error}
    end
  end
end
