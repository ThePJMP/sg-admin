defmodule SgAdmin.Groups.Changes.AddToCurrentWeekAttendances do
  @moduledoc """
  `GenerateAttendancesForGroup` snapshots the roster when a group is attached
  to a `Meeting`, so someone who joins afterwards would be missing from this
  week's capture screen. After a `Membership` becomes active and approved,
  adds its `Attendance` row (`:unmarked`) to the current week's meetings the
  group is attached to. Past weeks are left alone so history isn't invented.

  Same upsert as `GenerateAttendancesForGroup`, so it is a no-op when the row
  already exists (e.g. an approve on a membership that was already there).
  """
  use Ash.Resource.Change
  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, membership ->
      if membership.active and membership.approval_status == :approved do
        add_rows(membership)
      end

      {:ok, membership}
    end)
  end

  defp add_rows(membership) do
    week_date = Date.beginning_of_week(SgAdmin.LocalDate.today())

    SgAdmin.Groups.MeetingAttendanceGroup
    |> Ash.Query.filter(group_id == ^membership.group_id and meeting.week_date == ^week_date)
    |> Ash.read!(authorize?: false)
    |> Enum.each(fn mag ->
      SgAdmin.Groups.Attendance
      |> Ash.Changeset.for_create(
        :create,
        %{
          meeting_id: mag.meeting_id,
          profile_id: membership.profile_id,
          source_meeting_attendance_group_id: mag.id
        },
        authorize?: false,
        upsert?: true,
        upsert_identity: :unique_meeting_profile,
        upsert_fields: []
      )
      |> Ash.create!()
    end)
  end
end
