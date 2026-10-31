defmodule SgAdmin.Groups.Roles do
  @moduledoc """
  The `Membership.role`s that lead a group: manage it, take attendance, own
  follow-ups. Lives apart from `Membership` so policy checks can use it at
  compile time without a compile-order cycle. A group may have any number of
  leaders.
  """

  def leader_roles, do: [:leader, :coordinator]

  @doc """
  "Ana, Luis" for the leader memberships among `memberships` (profile
  loaded): responsible ones first, then coordinators, then by name — a stable
  order whatever the database returns. `nil` when there are none.
  """
  def leader_names(memberships) do
    memberships
    |> Enum.filter(&(&1.role in leader_roles()))
    |> Enum.sort_by(&{not &1.responsible?, &1.role != :coordinator, &1.profile.name})
    |> Enum.map_join(", ", & &1.profile.name)
    |> case do
      "" -> nil
      names -> names
    end
  end
end
