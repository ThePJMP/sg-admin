defmodule SgAdmin.Groups.Changes.GenerateAttendancesForTitle do
  @moduledoc """
  After a `MeetingAttendanceTitle` is created, creates an `Attendance` row
  (default `status: :unmarked`) for every `Profile` holding the attached
  `title_id` at the attached `scope_group_id` — an exact match, not a
  hierarchy walk, so only profiles granted the title at that specific
  scope are convened (see `SgAdmin.Groups.ProfileTitle`).
  """
  use Ash.Resource.Change
  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, meeting_attendance_title ->
      title_id = Ash.Changeset.get_attribute(changeset, :title_id)
      scope_group_id = Ash.Changeset.get_attribute(changeset, :scope_group_id)
      meeting_id = Ash.Changeset.get_attribute(changeset, :meeting_id)

      SgAdmin.Groups.ProfileTitle
      |> Ash.Query.filter(title_id == ^title_id and scope_group_id == ^scope_group_id)
      |> Ash.read!(authorize?: false)
      |> Enum.each(fn profile_title ->
        SgAdmin.Groups.Attendance
        |> Ash.Changeset.for_create(
          :create,
          %{
            meeting_id: meeting_id,
            profile_id: profile_title.profile_id,
            source_meeting_attendance_title_id: meeting_attendance_title.id
          },
          authorize?: false
        )
        |> Ash.create!()
      end)

      {:ok, meeting_attendance_title}
    end)
  end
end
