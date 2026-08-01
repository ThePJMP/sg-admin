defmodule SgAdmin.Groups.Queries.DescendantGroupsByType do
  @moduledoc """
  Finds every `Group` in `root_group_id`'s subtree (walked recursively down
  via `parent_id`) whose `group_type_id` matches `group_type_id` — at any
  depth, not just direct children, since the hierarchy nests arbitrarily
  (e.g. Red > Zona > Grupo). Mirrors the imperative ancestor-walk style of
  `SgAdmin.Groups.Checks.ActorManagesGroupRecursively`, but walking down the
  tree instead of up it.
  """
  require Ash.Query

  @max_hops 10

  def find(root_group_id, group_type_id) do
    collect([root_group_id], group_type_id, [], @max_hops)
  end

  @doc """
  Finds every `Group` of `group_type_id` anywhere in `organization_id` —
  fans `find/2` out across every root-level `Group` (`parent_id: nil`) in
  the organization, since a single subtree walk can't see groups that live
  under a different root (e.g. a different Red).
  """
  def find_in_organization(organization_id, group_type_id) do
    SgAdmin.Groups.Group
    |> Ash.Query.filter(organization_id == ^organization_id and is_nil(parent_id))
    |> Ash.read!(authorize?: false)
    |> Enum.flat_map(fn root ->
      if root.group_type_id == group_type_id do
        [root | find(root.id, group_type_id)]
      else
        find(root.id, group_type_id)
      end
    end)
  end

  defp collect(_frontier, _type_id, acc, 0), do: acc
  defp collect([], _type_id, acc, _hops_left), do: acc

  defp collect(frontier, type_id, acc, hops_left) do
    children =
      SgAdmin.Groups.Group
      |> Ash.Query.filter(parent_id in ^frontier)
      |> Ash.read!(authorize?: false)

    matching = Enum.filter(children, &(&1.group_type_id == type_id))
    next_frontier = Enum.map(children, & &1.id)

    collect(next_frontier, type_id, acc ++ matching, hops_left - 1)
  end
end
