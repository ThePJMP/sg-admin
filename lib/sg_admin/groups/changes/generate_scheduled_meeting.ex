defmodule SgAdmin.Groups.Changes.GenerateScheduledMeeting do
  @moduledoc """
  Backs `EventSchedule.generate_scheduled_meeting`, invoked once per active,
  weekday-matching `EventSchedule` by the daily `AshOban` trigger (see
  `oban` block on `SgAdmin.Groups.EventSchedule`).

  Gets-or-creates this week's `Meeting` for the schedule's organizing group,
  then:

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
    Ash.Changeset.after_action(changeset, fn _changeset, event_schedule ->
      {:ok, meeting} =
        SgAdmin.Groups.get_or_create_current_meeting(event_schedule.group_id, authorize?: false)

      if event_schedule.reporting_group_type_id do
        SgAdmin.Groups.Actions.AttachDescendantGroupsByType.call(
          meeting.id,
          event_schedule.group_id,
          event_schedule.reporting_group_type_id
        )
      end

      if event_schedule.reporting_title_id do
        attach_title(meeting.id, event_schedule)
      end

      {:ok, event_schedule}
    end)
  end

  defp attach_title(meeting_id, event_schedule) do
    already_attached? =
      SgAdmin.Groups.MeetingAttendanceTitle
      |> Ash.Query.filter(
        meeting_id == ^meeting_id and
          title_id == ^event_schedule.reporting_title_id and
          scope_group_id == ^event_schedule.reporting_title_scope_group_id
      )
      |> Ash.exists?(authorize?: false)

    unless already_attached? do
      SgAdmin.Groups.MeetingAttendanceTitle
      |> Ash.Changeset.for_create(
        :create,
        %{
          meeting_id: meeting_id,
          title_id: event_schedule.reporting_title_id,
          scope_group_id: event_schedule.reporting_title_scope_group_id
        },
        authorize?: false
      )
      |> Ash.create!()
    end
  end
end
