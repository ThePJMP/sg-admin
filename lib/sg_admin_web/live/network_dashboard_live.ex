defmodule SgAdminWeb.NetworkDashboardLive do
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups
  alias SgAdmin.Groups.AttendanceReport

  def mount(%{"id" => network_id}, _session, socket) do
    actor = socket.assigns.current_user
    network = Groups.get_network!(network_id, actor: actor)
    zones = Groups.list_zones!(actor: actor, query: [filter: [network_id: network.id]])

    rows =
      Enum.map(zones, fn zone ->
        activities = Groups.list_activities!(actor: actor, query: [filter: [zone_id: zone.id]])
        group_rows = AttendanceReport.by_group(activities, actor)

        %{
          zone: zone,
          average_percent: zone_average(group_rows)
        }
      end)

    {:ok,
     assign(socket, network: network, rows: rows, page_title: "Asistencia — #{network.name}")}
  end

  defp zone_average(group_rows) do
    percents = group_rows |> Enum.map(& &1.average_percent) |> Enum.reject(&is_nil/1)

    case percents do
      [] -> nil
      _ -> Float.round(Enum.sum(percents) / length(percents), 1)
    end
  end

  defp format_percent(nil), do: "—"
  defp format_percent(percent), do: "#{percent}%"

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title={@network.name}>
      <p class="text-sm opacity-70 mb-6">% de asistencia promedio por zona</p>

      <table class="table">
        <thead>
          <tr>
            <th>Zona</th>
            <th>Promedio</th>
            <th></th>
          </tr>
        </thead>
        <tbody>
          <tr :for={row <- @rows}>
            <td>{row.zone.name}</td>
            <td class="font-semibold">{format_percent(row.average_percent)}</td>
            <td>
              <.link navigate={~p"/zones/#{row.zone.id}"} class="link text-sm">
                Ver detalle
              </.link>
            </td>
          </tr>
        </tbody>
      </table>

      <p :if={@rows == []} class="text-sm opacity-70 mt-4">
        Esta red todavía no tiene zonas.
      </p>
    </Layouts.dashboard>
    """
  end
end
