defmodule SgAdminWeb.GroupChildrenDashboardLive do
  @moduledoc """
  Attendance roll-up for a `Group` with children: one row per direct child,
  averaging attendance across that child's own meetings and, recursively,
  all of its descendants' meetings. Replaces the old fixed-depth
  `NetworkDashboardLive` (one row per zone) and `ZoneDashboardLive` (one row
  per group) with a single view that works at any nesting depth.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups

  def mount(%{"id" => group_id}, _session, socket) do
    actor = socket.assigns.current_user
    group = Groups.get_group!(group_id, actor: actor)
    children = Groups.list_groups!(actor: actor, query: [filter: [parent_id: group.id]])

    rows =
      children
      |> Enum.map(&%{group: &1, average_percent: descendant_average_percent(&1, actor)})
      |> Enum.sort_by(& &1.group.name)

    {:ok,
     assign(socket, group: group, rows: rows, page_title: "Asistencia — #{group.name}")}
  end

  defp descendant_average_percent(group, actor) do
    percents = leaf_average_percents(group, actor)

    case percents do
      [] -> nil
      _ -> Float.round(Enum.sum(percents) / length(percents), 1)
    end
  end

  defp leaf_average_percents(group, actor) do
    case Groups.list_groups!(actor: actor, query: [filter: [parent_id: group.id]]) do
      [] ->
        [own_group] = SgAdmin.Groups.AttendanceReport.by_group([group], actor)
        List.wrap(own_group.average_percent)

      children ->
        Enum.flat_map(children, &leaf_average_percents(&1, actor))
    end
  end

  defp format_percent(nil), do: "—"
  defp format_percent(percent), do: "#{percent}%"

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title={@group.name}>
      <p class="text-sm opacity-70 mb-6">% de asistencia promedio por subgrupo</p>

      <table class="table">
        <thead>
          <tr>
            <th>Nombre</th>
            <th>Promedio</th>
            <th></th>
          </tr>
        </thead>
        <tbody>
          <tr :for={row <- @rows}>
            <td>{row.group.name}</td>
            <td class="font-semibold">{format_percent(row.average_percent)}</td>
            <td>
              <.link navigate={~p"/groups/#{row.group.id}/children"} class="link text-sm">
                Ver detalle
              </.link>
            </td>
          </tr>
        </tbody>
      </table>

      <p :if={@rows == []} class="text-sm opacity-70 mt-4">
        Este grupo todavía no tiene subgrupos.
      </p>
    </Layouts.dashboard>
    """
  end
end
