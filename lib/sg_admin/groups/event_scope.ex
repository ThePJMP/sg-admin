defmodule SgAdmin.Groups.EventScope do
  @moduledoc """
  Centralizes the group-scoped vs organization-scoped branching that
  `AttendanceLive`, `EventDashboardLive`, and `GroupAttendanceLive` would
  otherwise each reimplement (see `SgAdmin.Groups.Validations.ExactlyOneScope`
  for why an `Event`/`Meeting` has exactly one of `group_id`/`organization_id`).
  """
  require Ash.Query

  @doc """
  A displayable name for `event`'s scope — its organizing group's name, or
  its organization's name. Requires `event` to be loaded with `:group` or
  `:organization` per its scope.
  """
  def scope_name(%{group_id: group_id, group: group}) when not is_nil(group_id), do: group.name

  def scope_name(%{organization_id: organization_id, organization: org})
      when not is_nil(organization_id), do: org.name

  @doc """
  Every `Group` currently contributing attendance to `event` — for a
  group-scoped event, just its own organizing group; for an
  organization-scoped event, every group attached as a `MeetingAttendanceGroup`
  across any of its `Meeting`s (there's no single "own" roster to start from).
  """
  def attendee_group_ids(%{group_id: group_id}, _actor) when not is_nil(group_id), do: [group_id]

  def attendee_group_ids(%{organization_id: organization_id, id: event_id}, actor)
      when not is_nil(organization_id) do
    SgAdmin.Groups.MeetingAttendanceGroup
    |> Ash.Query.filter(meeting.event_id == ^event_id)
    |> Ash.read!(actor: actor, authorize?: false)
    |> Enum.map(& &1.group_id)
    |> Enum.uniq()
  end
end
