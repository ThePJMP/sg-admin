defmodule SgAdmin.Groups.Changes.AttachOwnGroupAsAttendanceSource do
  @moduledoc """
  After a `Meeting` is created, attaches its own `group_id` as a
  `MeetingAttendanceGroup` — which in turn generates `Attendance` rows for
  that group's active `Membership`s. Keeps the common case (a cell's weekly
  meeting tracking its own members) unchanged: further groups may be
  attached afterward for meetings that need multiple attendance rosters
  (e.g. an organization-wide service with several discipleship groups each
  contributing their own list). See `SgAdmin.Groups.MeetingAttendanceGroup`.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, meeting ->
      group_id = Ash.Changeset.get_attribute(changeset, :group_id)

      SgAdmin.Groups.MeetingAttendanceGroup
      |> Ash.Changeset.for_create(
        :create,
        %{meeting_id: meeting.id, group_id: group_id},
        authorize?: false
      )
      |> Ash.create!()

      {:ok, meeting}
    end)
  end
end
