defmodule SgAdmin.Groups.Changes.GenerateAttendancesForGroup do
  @moduledoc """
  After a `MeetingAttendanceGroup` is created, creates an `Attendance` row
  (default `status: :unmarked`) for every active, approved `Membership`'s
  `profile` in its attached `group` — every role, not just `:member` — so the
  attendance-capture screen only needs to toggle existing rows, never
  create them.

  A profile can belong to more than one group attached to the same
  `Meeting` — e.g. a mentor who is both a direct disciple of one mentoría
  and the leader of their own nested one, with both groups attached to the
  same organization-scoped event. `Attendance`'s `unique_meeting_profile`
  identity allows only one row per profile per meeting, so whichever
  attached group is processed first keeps the row (and stays its
  `source_meeting_attendance_group`); later attachments upsert onto the
  same identity as a no-op instead of erroring.
  """
  use Ash.Resource.Change
  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, meeting_attendance_group ->
      group_id = Ash.Changeset.get_attribute(changeset, :group_id)
      meeting_id = Ash.Changeset.get_attribute(changeset, :meeting_id)

      SgAdmin.Groups.Membership
      |> Ash.Query.filter(
        group_id == ^group_id and active == true and approval_status == :approved
      )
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
          authorize?: false,
          upsert?: true,
          upsert_identity: :unique_meeting_profile,
          upsert_fields: []
        )
        |> Ash.create!()
      end)

      {:ok, meeting_attendance_group}
    end)
  end
end
