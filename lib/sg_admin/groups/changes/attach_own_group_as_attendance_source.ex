defmodule SgAdmin.Groups.Changes.AttachOwnGroupAsAttendanceSource do
  @moduledoc """
  After a group-scoped `Meeting` is created, attaches its own `group_id` as
  a `MeetingAttendanceGroup` — which in turn generates `Attendance` rows for
  that group's active `Membership`s. Keeps the common case (a cell's weekly
  meeting tracking its own members) unchanged: further groups may be
  attached afterward for meetings that need multiple attendance rosters
  (e.g. an organization-wide service with several discipleship groups each
  contributing their own list). See `SgAdmin.Groups.MeetingAttendanceGroup`.

  A no-op for an organization-scoped `Meeting` (`group_id: nil`) — there's
  no "own group" roster to attach; its entire roster comes from descendant
  groups attached via `SgAdmin.Groups.Actions.AttachDescendantGroupsByType`.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, meeting ->
      attach_own_group(meeting, Ash.Changeset.get_attribute(changeset, :group_id))

      {:ok, meeting}
    end)
  end

  defp attach_own_group(_meeting, nil), do: :ok

  defp attach_own_group(meeting, group_id) do
    SgAdmin.Groups.MeetingAttendanceGroup
    |> Ash.Changeset.for_create(
      :create,
      %{meeting_id: meeting.id, group_id: group_id},
      authorize?: false
    )
    |> Ash.create!()

    :ok
  end
end
