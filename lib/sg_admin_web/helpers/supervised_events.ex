defmodule SgAdminWeb.Helpers.SupervisedEvents do
  @moduledoc """
  Finds active, tracked, organization-scoped `Event`s fed by groups
  *beneath* `group` in the hierarchy — e.g. a "Red" leader overseeing
  several "Grupo pequeño" descendants two levels down. Complements
  `SgAdmin.Groups.TrackedEvents`, which answers "what does my own group's roster
  contribute to" (walking up, and generating/attaching this week's
  `Meeting` for `group` itself). This answers a different question —
  "what do groups I supervise already contribute to" — so it's read-only:
  each descendant group's own leader is the one who generates/attaches its
  `Meeting` via `SgAdmin.Groups.TrackedEvents`; this only surfaces events that
  already have a matching descendant type somewhere in the subtree,
  without touching any `Meeting`.

  Group-scoped events are out of scope here: their
  `reporting_group_type_id` always names the organizing group's own type
  (a group collecting its own sub-groups' roster, e.g. a weekly Culto), so
  they're already fully covered by `SgAdmin.Groups.TrackedEvents`'s upward walk —
  there are no group-scoped events in practice whose reporting type
  belongs to some other branch of the tree.
  """

  @doc """
  Active, tracked, organization-scoped `Event`s whose
  `reporting_group_type_id` matches a `group_type_id` found anywhere in
  `group`'s subtree (excluding `group` itself — that's
  `SgAdmin.Groups.TrackedEvents`'s job).
  """
  def resolve(%{organization_id: nil}), do: []

  def resolve(group) do
    case descendant_type_ids(group.id) do
      [] -> []
      type_ids -> organization_events(group.organization_id, type_ids)
    end
  end

  defp descendant_type_ids(group_id) do
    SgAdmin.Groups.list_groups!(authorize?: false, query: [filter: [parent_id: group_id]])
    |> case do
      [] ->
        []

      children ->
        Enum.map(children, & &1.group_type_id) ++
          Enum.flat_map(children, &descendant_type_ids(&1.id))
    end
    |> Enum.uniq()
    |> Enum.reject(&is_nil/1)
  end

  defp organization_events(organization_id, type_ids) do
    SgAdmin.Groups.list_events!(
      authorize?: false,
      query: [
        filter: [
          organization_id: organization_id,
          tracks_attendance?: true,
          reporting_group_type_id: [in: type_ids]
        ]
      ]
    )
  end
end
