defmodule SgAdminWeb.ZoneDashboardLive do
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups
  alias SgAdmin.Groups.AttendanceReport

  def mount(%{"id" => zone_id}, _session, socket) do
    actor = socket.assigns.current_user
    zone = Groups.get_zone!(zone_id, actor: actor)
    activities = Groups.list_activities!(actor: actor, query: [filter: [zone_id: zone.id]])
    rows = AttendanceReport.by_group(activities, actor)

    {:ok,
     assign(socket,
       zone: zone,
       rows: rows,
       weeks: common_weeks(rows),
       page_title: "Asistencia — #{zone.name}"
     )}
  end

  defp common_weeks(rows) do
    rows
    |> Enum.flat_map(fn row -> Enum.map(row.weeks, & &1.week_date) end)
    |> Enum.uniq()
    |> Enum.sort(Date)
  end

  defp percent_for(row, week_date) do
    case Enum.find(row.weeks, &(&1.week_date == week_date)) do
      %{percent: percent} -> percent
      nil -> nil
    end
  end

  defp format_percent(nil), do: "—"
  defp format_percent(percent), do: "#{percent}%"

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title={@zone.name}>
      <p class="text-sm opacity-70 mb-6">% de asistencia por grupo (últimas semanas)</p>

      <div class="overflow-x-auto">
        <table class="table">
          <thead>
            <tr>
              <th>Grupo</th>
              <th :for={week <- @weeks}>{week}</th>
              <th>Promedio</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={row <- @rows}>
              <td>{row.activity.name}</td>
              <td :for={week <- @weeks}>{format_percent(percent_for(row, week))}</td>
              <td class="font-semibold">{format_percent(row.average_percent)}</td>
            </tr>
          </tbody>
        </table>
      </div>

      <p :if={@rows == []} class="text-sm opacity-70 mt-4">
        Esta zona todavía no tiene grupos.
      </p>
    </Layouts.dashboard>
    """
  end
end
