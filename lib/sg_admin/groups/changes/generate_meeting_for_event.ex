defmodule SgAdmin.Groups.Changes.GenerateMeetingForEvent do
  @moduledoc """
  Backs `Event.generate_meeting`. For a recurring event, invoked once per
  active, tracked, weekday-matching event by the daily `AshOban` trigger
  (see `oban` block on `SgAdmin.Groups.Event`) — gets-or-creates this week's
  `Meeting`. For a one-off tracked event, invoked directly (e.g. from the
  admin UI on creation) — gets-or-creates its single `Meeting`, dated to the
  event's own `date`. Pass the `:week_date` argument to target an arbitrary
  past week instead (any date within it) — used by `AttendanceLive` to let
  an admin backfill an organization-scoped event's combined `Meeting` for a
  week the daily trigger missed (e.g. the server was down), mirroring how a
  group-scoped event's one-off past-week `Meeting` is already
  manually creatable via `SgAdmin.Groups.get_or_create_current_meeting/3`.

  A group-scoped event gets its `Meeting` via
  `SgAdmin.Groups.get_or_create_current_meeting/3` (which also resolves a
  shared meeting the group may already be attached to). An
  organization-scoped event has no such sibling-attachment case — it
  creates its `Meeting` directly, get-or-create by hand keyed on
  `organization_id` + week + `event_id`.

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
    Ash.Changeset.after_action(changeset, fn changeset, event ->
      week_date = week_date(changeset, event)
      {:ok, meeting} = get_or_create_meeting(event, week_date)

      :ok = attach_sources(meeting, event)

      {:ok, event}
    end)
  end

  defp week_date(changeset, event) do
    case Ash.Changeset.get_argument(changeset, :week_date) do
      nil -> default_week_date(event)
      date -> Date.beginning_of_week(date)
    end
  end

  defp default_week_date(%{is_recurring?: true}),
    do: Date.beginning_of_week(SgAdmin.LocalDate.today())

  defp default_week_date(%{is_recurring?: false, date: date}), do: Date.beginning_of_week(date)

  defp get_or_create_meeting(%{group_id: group_id} = event, week_date)
       when not is_nil(group_id) do
    SgAdmin.Groups.get_or_create_current_meeting(
      group_id,
      %{week_date: week_date, event_id: event.id},
      authorize?: false
    )
  end

  defp get_or_create_meeting(%{organization_id: organization_id} = event, week_date)
       when not is_nil(organization_id) do
    SgAdmin.Groups.Meeting
    |> Ash.Query.filter(
      organization_id == ^organization_id and week_date == ^week_date and event_id == ^event.id
    )
    |> Ash.read_one(authorize?: false)
    |> case do
      {:ok, nil} ->
        SgAdmin.Groups.Meeting
        |> Ash.Changeset.for_create(
          :create,
          %{organization_id: organization_id, week_date: week_date, event_id: event.id},
          authorize?: false
        )
        |> Ash.create()

      {:ok, meeting} ->
        {:ok, meeting}

      {:error, error} ->
        {:error, error}
    end
  end

  @doc """
  Attaches `event`'s reporting sources (descendant groups by
  `reporting_group_type_id`, title by `reporting_title_id`) to `meeting` —
  the same attachment behavior the `generate_meeting` action applies, but
  reusable for a `Meeting` already gotten-or-created for an arbitrary week,
  e.g. when a leader manually creates a one-off meeting for a past week from
  `AttendanceLive` (see `AttendanceLive.handle_event/3` for
  `"create_meeting_for_week"` — it can't go through `generate_meeting`
  itself, since that action's policy requires `roles: [:coordinator]`, not
  just group-management).
  """
  def attach_sources(meeting, event) do
    attach_reporting_group_type(meeting, event)

    if event.reporting_title_id do
      attach_title(meeting.id, event)
    end

    :ok
  end

  defp attach_reporting_group_type(_meeting, %{reporting_group_type_id: nil}), do: :ok

  defp attach_reporting_group_type(meeting, %{group_id: group_id} = event)
       when not is_nil(group_id) do
    SgAdmin.Groups.Actions.AttachDescendantGroupsByType.call(
      meeting.id,
      group_id,
      event.reporting_group_type_id
    )
  end

  defp attach_reporting_group_type(meeting, %{organization_id: organization_id} = event)
       when not is_nil(organization_id) do
    SgAdmin.Groups.Actions.AttachDescendantGroupsByType.call_for_organization(
      meeting.id,
      organization_id,
      event.reporting_group_type_id
    )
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
