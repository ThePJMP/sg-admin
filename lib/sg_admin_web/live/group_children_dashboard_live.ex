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
  alias SgAdmin.Groups.AttendanceThresholds

  def mount(%{"id" => group_id}, _session, socket) do
    actor = socket.assigns.current_user
    group = Groups.get_group!(group_id, actor: actor)
    children = Groups.list_groups!(actor: actor, query: [filter: [parent_id: group.id], load: [:leaders]])

    child_ids = Enum.map(children, & &1.id)

    member_counts =
      if child_ids == [] do
        %{}
      else
        Groups.list_group_memberships!(
          actor: actor,
          query: [filter: [group_id: [in: child_ids], active: true]]
        )
        |> Enum.frequencies_by(& &1.group_id)
      end

    rows =
      children
      |> Enum.map(fn child ->
        %{
          group: child,
          average_percent: descendant_average_percent(child, actor),
          leader: List.first(child.leaders),
          member_count: Map.get(member_counts, child.id, 0)
        }
      end)
      |> Enum.sort_by(& &1.group.name)

    groups_without_leader = Enum.count(rows, &is_nil(&1.leader))

    {:ok,
     assign(socket,
       group: group,
       rows: rows,
       groups_without_leader: groups_without_leader,
       page_title: "Asistencia — #{group.name}"
     )}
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

  defp health_label(percent) do
    case AttendanceThresholds.status(percent) do
      :pending -> {"Pendiente", "badge-ghost"}
      :good -> {"", "badge-success"}
      :regular -> {"", "badge-warning"}
      :low -> {"", "badge-error"}
    end
  end

  defp progress_class(percent) do
    case AttendanceThresholds.status(percent) do
      :pending -> "progress-neutral"
      :good -> "progress-success"
      :regular -> "progress-warning"
      :low -> "progress-error"
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} person_preview={@person_preview} page_title={@group.name}>
      <div class="flex items-center justify-between mb-6">
        <p class="text-sm opacity-70">% de asistencia promedio por subgrupo</p>
        <span :if={@groups_without_leader > 0} class="badge badge-error badge-sm">
          {@groups_without_leader} sin líder
        </span>
      </div>

      <table class="table">
        <thead>
          <tr>
            <th>Nombre</th>
            <th>Líder</th>
            <th>Miembros</th>
            <th>Promedio</th>
            <th>Estado</th>
            <th></th>
          </tr>
        </thead>
        <tbody>
          <tr :for={row <- @rows}>
            <td class="font-medium">
              {row.group.name}
              <span :if={is_nil(row.leader)} class="badge badge-error badge-xs ml-1">sin líder</span>
            </td>
            <td class="opacity-70">
              <.person_link :if={row.leader} profile={row.leader} />
              <span :if={!row.leader}>—</span>
            </td>
            <td>{row.member_count}</td>
            <td class="min-w-40">
              <div class="flex items-center gap-2">
                <progress
                  class={"progress w-28 #{progress_class(row.average_percent)}"}
                  value={row.average_percent || 0}
                  max="100"
                />
                <span class="text-sm font-semibold tabular-nums w-10">
                  {format_percent(row.average_percent)}
                </span>
              </div>
            </td>
            <td>
              <% {label, class} = health_label(row.average_percent) %>
              <span class={"badge badge-sm #{class}"}>{label}</span>
            </td>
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
