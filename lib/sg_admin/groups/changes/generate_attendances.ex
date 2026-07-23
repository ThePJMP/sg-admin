defmodule SgAdmin.Groups.Changes.GenerateAttendances do
  @moduledoc """
  After a `Meeting` is created, creates an `Attendance` row (default
  `status: :unmarked`) for every active `Membership` of its group — every
  role, not just `:member` — so the attendance-capture screen only needs to
  toggle existing rows, never create them.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, meeting ->
      group_id = Ash.Changeset.get_attribute(changeset, :group_id)

      SgAdmin.Groups.Membership
      |> Ash.Query.filter(group_id == ^group_id and active == true)
      |> Ash.read!(authorize?: false)
      |> Enum.each(fn membership ->
        SgAdmin.Groups.Attendance
        |> Ash.Changeset.for_create(
          :create,
          %{meeting_id: meeting.id, membership_id: membership.id},
          authorize?: false
        )
        |> Ash.create!()
      end)

      {:ok, meeting}
    end)
  end
end
