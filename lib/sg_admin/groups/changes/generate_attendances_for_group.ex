defmodule SgAdmin.Groups.Changes.GenerateAttendancesForGroup do
  @moduledoc """
  After a `MeetingAttendanceGroup` is created, creates an `Attendance` row
  (default `status: :unmarked`) for every active `Membership`'s `profile`
  in its attached `group` — every role, not just `:member` — so the
  attendance-capture screen only needs to toggle existing rows, never
  create them.
  """
  use Ash.Resource.Change
  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, meeting_attendance_group ->
      group_id = Ash.Changeset.get_attribute(changeset, :group_id)
      meeting_id = Ash.Changeset.get_attribute(changeset, :meeting_id)

      SgAdmin.Groups.Membership
      |> Ash.Query.filter(group_id == ^group_id and active == true)
      |> Ash.read!(authorize?: false)
      |> Enum.each(fn membership ->
        SgAdmin.Groups.Attendance
        |> Ash.Changeset.for_create(
          :create,
          %{
            meeting_id: meeting_id,
            profile_id: membership.profile_id,
            source_meeting_attendance_group_id: meeting_attendance_group.id
          },
          authorize?: false
        )
        |> Ash.create!()
      end)

      {:ok, meeting_attendance_group}
    end)
  end
end
