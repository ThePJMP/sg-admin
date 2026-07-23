defmodule SgAdmin.Groups.Changes.GenerateAttendances do
  @moduledoc """
  After a `Meeting` is created, creates an `Attendance` row (default
  `status: :unmarked`) for every active `Membership` of its activity —
  both `:member` and `:leader` roles — so the attendance-capture screen
  only needs to toggle existing rows, never create them.

  Behavior change from the old `Member`-only version: leaders who lead an
  activity now get their own attendance row tracked too, since leadership
  is just another `Membership` role rather than a separate table.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, meeting ->
      activity_id = Ash.Changeset.get_attribute(changeset, :activity_id)

      SgAdmin.Groups.Membership
      |> Ash.Query.filter(activity_id == ^activity_id and active == true)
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
