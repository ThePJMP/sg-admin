defmodule SgAdminWeb.EventDashboardLive do
  @moduledoc """
  Per-event attendance dashboard: the event-scoped counterpart to the old
  `GroupDashboardLive`. Summary tiles, a member-by-week breakdown with a
  trend sparkline, and low-attendance alerts — all scoped to one tracked
  `Event`'s `Meeting`s instead of every `Meeting` a group has ever had, so a
  group with multiple tracked events (e.g. "Culto" and "Reunión de
  oración") gets one independent panel per event.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups
  alias SgAdmin.Groups.EventAttendanceReport

  def mount(%{"id" => event_id}, _session, socket) do
    actor = socket.assigns.current_user
    event = Groups.get_event!(event_id, actor: actor, load: [:group])
    report = EventAttendanceReport.by_member(event, actor)

    {:ok,
     assign(socket,
       event: event,
       report: report,
       page_title: "Panel — #{event.title || event.group.name}"
     )}
  end

  defp format_percent(nil), do: "—"
  defp format_percent(percent), do: "#{percent}%"

  defp status_label(:present), do: "Presente"
  defp status_label(:absent), do: "Ausente"
  defp status_label(:justified), do: "Justificado"
  defp status_label(:unmarked), do: "Sin registrar"
  defp status_label(nil), do: "Sin registrar"

  defp status_badge_class(:present), do: "badge-success"
  defp status_badge_class(:justified), do: "badge-warning"
  defp status_badge_class(:absent), do: "badge-error"
  defp status_badge_class(_), do: "badge-ghost"

  defp health_label(nil), do: {"Pendiente", "badge-ghost"}
  defp health_label(percent) when percent >= 80.0, do: {"#{percent}% · Bien", "badge-success"}
  defp health_label(percent) when percent >= 65.0, do: {"#{percent}% · Regular", "badge-warning"}
  defp health_label(percent), do: {"#{percent}% · Bajo", "badge-error"}

  defp trend_points(statuses) do
    marked = Enum.reject(statuses, &(&1 == :unmarked))
    values = Enum.map(marked, &if(&1 == :present, do: 1, else: 0))
    width = 60
    height = 20

    case values do
      [] ->
        nil

      [single] ->
        y = height - single * height
        "0,#{y} #{width},#{y}"

      _ ->
        step = width / (length(values) - 1)

        values
        |> Enum.with_index()
        |> Enum.map_join(" ", fn {v, i} -> "#{Float.round(i * step, 1)},#{height - v * height}" end)
    end
  end

  defp trend_delta(statuses) do
    marked = Enum.reject(statuses, &(&1 == :unmarked))
    values = Enum.map(marked, &if(&1 == :present, do: 1, else: 0))
    half = div(length(values), 2)

    case values do
      list when length(list) < 2 ->
        nil

      list ->
        {first_half, second_half} = Enum.split(list, half)
        avg = fn xs -> Enum.sum(xs) / length(xs) end
        Float.round((avg.(second_half) - avg.(first_half)) * 100, 0)
    end
  end

  defp active_member_count(report), do: length(report.rows)

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title={@event.title || @event.group.name}>
      <div class="flex items-center justify-between mb-6">
        <p class="text-sm opacity-70">
          Panel de asistencia — {@event.title || @event.group.name}
          <span class="opacity-60">· {@event.group.name}</span>
        </p>
        <div class="flex gap-2">
          <.link navigate={~p"/groups/#{@event.group.id}/members"} class="link text-sm">Miembros</.link>
          <.link navigate={~p"/groups/#{@event.group.id}/attendance"} class="link text-sm">Tomar asistencia</.link>
        </div>
      </div>

      <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-4 gap-4 mb-6">
        <div class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body p-4">
            <p class="text-xs uppercase opacity-60">Asistencia promedio</p>
            <p class="text-2xl font-bold">{format_percent(@report.average_percent)}</p>
            <p class="text-xs opacity-60">últimas {length(@report.weeks)} semanas</p>
          </div>
        </div>
        <div class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body p-4">
            <p class="text-xs uppercase opacity-60">Miembros en alerta</p>
            <p class="text-2xl font-bold">{length(@report.alerts)}</p>
            <p class="text-xs opacity-60">atención requerida</p>
          </div>
        </div>
        <div class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body p-4">
            <p class="text-xs uppercase opacity-60">Sin registrar</p>
            <p class="text-2xl font-bold">
              {Enum.count(@report.rows, &(&1.last_status in [:unmarked, nil]))}
            </p>
            <p class="text-xs opacity-60">última reunión</p>
          </div>
        </div>
        <div class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body p-4">
            <p class="text-xs uppercase opacity-60">Miembros</p>
            <p class="text-2xl font-bold">{active_member_count(@report)}</p>
            <p class="text-xs opacity-60">activos</p>
          </div>
        </div>
      </div>

      <div class="card bg-base-100 shadow-sm border border-base-300">
        <div class="overflow-x-auto">
          <table class="table">
            <thead>
              <tr>
                <th>Miembro</th>
                <th>Presente</th>
                <th>Última reunión</th>
                <th>Tendencia ({length(@report.weeks)} sem.)</th>
                <th>Estado</th>
              </tr>
            </thead>
            <tbody>
              <tr :for={row <- @report.rows}>
                <td class="font-medium">
                  {row.membership.profile.name}
                  <span :if={row.membership.role == :leader} class="badge badge-sm ml-1">líder</span>
                </td>
                <td>
                  <span :if={row.meeting_count > 0}>{row.present_count} / {row.meeting_count}</span>
                  <span :if={row.meeting_count == 0} class="opacity-60">Sin registrar</span>
                </td>
                <td>
                  <span class={"badge badge-sm #{status_badge_class(row.last_status)}"}>
                    {status_label(row.last_status)}
                  </span>
                </td>
                <td>
                  <div :if={trend_points(row.statuses)} class="flex items-center gap-2">
                    <svg viewBox="0 0 60 20" width="60" height="20" class="opacity-80">
                      <polyline
                        points={trend_points(row.statuses)}
                        fill="none"
                        stroke="currentColor"
                        stroke-width="2"
                        class={if(is_number(trend_delta(row.statuses)) && trend_delta(row.statuses) < 0, do: "text-error", else: "text-success")}
                      />
                    </svg>
                    <span
                      :if={trend_delta(row.statuses)}
                      class={"text-xs #{if trend_delta(row.statuses) < 0, do: "text-error", else: "text-success"}"}
                    >
                      {if trend_delta(row.statuses) > 0, do: "+"}{trunc(trend_delta(row.statuses))} pts
                    </span>
                  </div>
                  <span :if={!trend_points(row.statuses)} class="opacity-60 text-xs">Sin datos</span>
                </td>
                <td>
                  <% {label, class} = health_label(row.percent) %>
                  <span class={"badge badge-sm #{class}"}>{label}</span>
                </td>
              </tr>
            </tbody>
          </table>
        </div>

        <p :if={@report.rows == []} class="text-sm opacity-70 p-4">
          Este grupo todavía no tiene miembros activos.
        </p>
      </div>

      <div :if={@report.alerts != []} class="card bg-base-100 shadow-sm border border-base-300 mt-6">
        <div class="card-body">
          <h2 class="card-title text-base">Alertas</h2>
          <ul class="text-sm divide-y divide-base-200">
            <li :for={alert <- @report.alerts} class="py-2 flex items-center gap-2">
              <span class="inline-block w-2 h-2 rounded-full bg-error"></span>
              {alert.membership.profile.name} — por debajo del {trunc(65)}% de asistencia
            </li>
          </ul>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end
end
