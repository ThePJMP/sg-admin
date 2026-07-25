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
