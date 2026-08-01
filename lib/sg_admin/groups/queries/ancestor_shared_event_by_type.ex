defmodule SgAdmin.Groups.Queries.AncestorSharedEventByType do
  @moduledoc """
  Walks `group`'s ancestor chain (via `parent_id`) looking for active,
  tracked events whose `reporting_group_type_id` matches `group`'s own
  `group_type_id` — the events `group` would auto-contribute its roster to
  as a `MeetingAttendanceGroup`. Mirrors `DescendantGroupsByType`'s walk,
  but upward instead of downward. Stops walking past the first ancestor
  hop with any match, but a single hop (or the organization fallback) may
  itself yield more than one event — a `GroupType` can legitimately feed
  more than one event at once (e.g. a "Mentoría" group's roster counted
  in both "Celebración" and "Tabernáculo de Oración" the same week).
  """
  require Ash.Query

  @max_hops 10

  def find(nil, _group_type_id), do: []
  def find(_group_id, nil), do: []

  def find(group_id, group_type_id) do
    walk(group_id, group_type_id, @max_hops)
  end

  @doc """
  Like `find/2`, but when no group-scoped ancestor event matches, falls
  back to a direct organization-scoped `Event` lookup — for a `group`
  reporting into a shared event declared on the `Organization` itself
  rather than on any of its ancestors (e.g. a "Grupo pequeño" under any
  "Red" network reporting into one org-wide "Reunión de Grupos Pequeños").
  """
  def find_with_org_fallback(group_id, group_type_id, organization_id) do
    case find(group_id, group_type_id) do
      [] -> find_organization_events(organization_id, group_type_id)
      events -> events
    end
  end

  defp find_organization_events(nil, _group_type_id), do: []
  defp find_organization_events(_organization_id, nil), do: []

  defp find_organization_events(organization_id, group_type_id) do
    SgAdmin.Groups.Event
    |> Ash.Query.filter(
      organization_id == ^organization_id and active? == true and tracks_attendance? == true and
        reporting_group_type_id == ^group_type_id
    )
    |> Ash.read!(authorize?: false)
  end

  defp walk(_group_id, _group_type_id, 0), do: []

  defp walk(group_id, group_type_id, hops_left) do
    SgAdmin.Groups.Event
    |> Ash.Query.filter(
      group_id == ^group_id and active? == true and tracks_attendance? == true and
        reporting_group_type_id == ^group_type_id
    )
    |> Ash.read!(authorize?: false)
    |> case do
      [] ->
        case Ash.get(SgAdmin.Groups.Group, group_id, authorize?: false) do
          {:ok, %{parent_id: nil}} -> []
          {:ok, %{parent_id: parent_id}} -> walk(parent_id, group_type_id, hops_left - 1)
          _ -> []
        end

      events ->
        events
    end
  end
end
