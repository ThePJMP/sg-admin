defmodule SgAdmin.Groups.Queries.SubtreeMemberCount do
  @moduledoc """
  Counts distinct profiles with an approved, non-guest membership (any
  role) anywhere in `root_group_id`'s subtree (the group itself plus every
  descendant, walked recursively down via `parent_id`) — a profile
  belonging to both a group and one of its descendants only counts once.
  Mirrors the frontier-walk style of `DescendantGroupsByType` rather than a
  SQL recursive CTE, since the hierarchy here is shallow in practice.
  """
  require Ash.Query

  @max_hops 10

  def count(root_group_id) do
    [root_group_id]
    |> collect_group_ids([root_group_id], @max_hops)
    |> count_distinct_members()
  end

  defp collect_group_ids([], acc, _hops_left), do: acc
  defp collect_group_ids(_frontier, acc, 0), do: acc

  defp collect_group_ids(frontier, acc, hops_left) do
    children =
      SgAdmin.Groups.Group
      |> Ash.Query.filter(parent_id in ^frontier)
      |> Ash.Query.select([:id])
      |> Ash.read!(authorize?: false)

    child_ids = Enum.map(children, & &1.id)
    collect_group_ids(child_ids, acc ++ child_ids, hops_left - 1)
  end

  defp count_distinct_members(group_ids) do
    SgAdmin.Groups.Membership
    |> Ash.Query.filter(
      group_id in ^group_ids and approval_status == :approved and kind == :member
    )
    |> Ash.Query.select([:profile_id])
    |> Ash.read!(authorize?: false)
    |> Enum.uniq_by(& &1.profile_id)
    |> length()
  end
end
