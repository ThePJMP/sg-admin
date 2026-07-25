defmodule SgAdmin.Groups.Changes.GenerateMeetingForEvent do
  @moduledoc """
  Backs `Event.generate_meeting`. For a recurring event, invoked once per
  active, tracked, weekday-matching event by the daily `AshOban` trigger
  (see `oban` block on `SgAdmin.Groups.Event`) — gets-or-creates this week's
  `Meeting`. For a one-off tracked event, invoked directly (e.g. from the
  admin UI on creation) — gets-or-creates its single `Meeting`, dated to the
  event's own `date`.

  Either way, once the `Meeting` exists for this `event_id` (+ week, for
  recurring events):

    * attaches every descendant group matching `reporting_group_type_id`
      via `SgAdmin.Groups.Actions.AttachDescendantGroupsByType`, if set.
    * attaches `reporting_title_id` (scoped to
      `reporting_title_scope_group_id`) as a `MeetingAttendanceTitle`, if
      set — skipped if already attached, since this can run against a
      `Meeting` that already has it attached from a previous run.
  """
  use Ash.Resource.Change
  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, event ->
      week_date =
        if event.is_recurring? do
          Date.beginning_of_week(Date.utc_today())
        else
          Date.beginning_of_week(event.date)
        end

      {:ok, meeting} = get_or_create_meeting(event, week_date)

      if event.reporting_group_type_id do
        SgAdmin.Groups.Actions.AttachDescendantGroupsByType.call(
          meeting.id,
          event.group_id,
          event.reporting_group_type_id
        )
      end

      if event.reporting_title_id do
        attach_title(meeting.id, event)
      end

      {:ok, event}
    end)
  end

  defp get_or_create_meeting(event, week_date) do
    SgAdmin.Groups.Meeting
    |> Ash.Query.filter(event_id == ^event.id and week_date == ^week_date)
    |> Ash.read_one(authorize?: false)
    |> case do
      {:ok, nil} ->
        create_or_attach_meeting(event, week_date)

      {:ok, meeting} ->
        {:ok, meeting}
    end
  end

  defp create_or_attach_meeting(event, week_date) do
    case SgAdmin.Groups.get_or_create_current_meeting(event.group_id, %{week_date: week_date},
           authorize?: false
         ) do
      {:ok, %{event_id: nil} = meeting} ->
        meeting
        |> Ash.Changeset.for_update(:attach_event, %{event_id: event.id}, authorize?: false)
        |> Ash.update()

      {:ok, meeting} ->
        {:ok, meeting}

      {:error, error} ->
        {:error, error}
    end
  end

  defp attach_title(meeting_id, event) do
    already_attached? =
      SgAdmin.Groups.MeetingAttendanceTitle
      |> Ash.Query.filter(
        meeting_id == ^meeting_id and
          title_id == ^event.reporting_title_id and
          scope_group_id == ^event.reporting_title_scope_group_id
      )
      |> Ash.exists?(authorize?: false)

    unless already_attached? do
      SgAdmin.Groups.MeetingAttendanceTitle
      |> Ash.Changeset.for_create(
        :create,
        %{
          meeting_id: meeting_id,
          title_id: event.reporting_title_id,
          scope_group_id: event.reporting_title_scope_group_id
        },
        authorize?: false
      )
      |> Ash.create!()
    end
  end
end
