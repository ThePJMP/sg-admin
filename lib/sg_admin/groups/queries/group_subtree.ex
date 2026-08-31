defmodule SgAdmin.Groups.Queries.GroupSubtree do
  @moduledoc """
  Every `Group` in the subtree(s) rooted at the given groups — the roots
  plus all descendants at any depth, regardless of `group_type`. Used to
  scope network-wide reports and the alert engine to whatever a leader
  manages. Unlike `DescendantGroupsByType`, this doesn't filter by type.
  """
  alias SgAdmin.Groups

  @max_hops 10

  @doc "Deduplicated list of `Group` structs: `roots` plus every descendant."
  def groups(roots) when is_list(roots) do
    collect(roots, Enum.map(roots, & &1.id), @max_hops)
  end

  @doc "Just the ids from `groups/1`."
  def ids(roots), do: roots |> groups() |> Enum.map(& &1.id)

  defp collect(acc, _frontier, 0), do: Enum.uniq_by(acc, & &1.id)
  defp collect(acc, [], _hops), do: Enum.uniq_by(acc, & &1.id)

  defp collect(acc, frontier, hops) do
    case Groups.list_groups!(authorize?: false, query: [filter: [parent_id: [in: frontier]]]) do
      [] -> Enum.uniq_by(acc, & &1.id)
      children -> collect(acc ++ children, Enum.map(children, & &1.id), hops - 1)
    end
  end
end
