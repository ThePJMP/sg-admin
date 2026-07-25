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

      {:ok, meeting} =
        SgAdmin.Groups.get_or_create_current_meeting(
          event.group_id,
          %{week_date: week_date, event_id: event.id},
          authorize?: false
        )

      :ok = attach_sources(meeting, event)

      {:ok, event}
    end)
  end

  @doc """
  Attaches `event`'s reporting sources (descendant groups by
  `reporting_group_type_id`, title by `reporting_title_id`) to `meeting` —
  the same attachment behavior the `generate_meeting` action applies, but
  reusable for a `Meeting` already gotten-or-created for an arbitrary week,
  e.g. when a leader manually creates a one-off meeting for a past week from
  `AttendanceLive`.
  """
  def attach_sources(meeting, event) do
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

    :ok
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
