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
  alias SgAdminWeb.Helpers.EventScope

  def mount(%{"id" => event_id}, _session, socket) do
    actor = socket.assigns.current_user
    event = Groups.get_event!(event_id, actor: actor, load: [:group, :organization])
    ensure_meeting_exists(event, actor)
    report = EventAttendanceReport.by_member(event, actor)
    led_group_id = actor_led_group_id(report.group_tree, actor)

    {:ok,
     assign(socket,
       event: event,
       report: report,
       group_tree: hoist_led_group(report.group_tree, led_group_id),
       page_title: "Panel — #{event.title || EventScope.scope_name(event)}"
     )}
  end

  defp ensure_meeting_exists(event, actor) do
    if EventScope.attendee_group_ids(event, actor) == [] do
      Groups.generate_event_meeting!(event, actor: actor, authorize?: false)
    end

    :ok
  end

  defp actor_led_group_id(tree, actor) do
    profile_id = SgAdmin.Groups.Checks.ActorProfile.id(actor)

    if profile_id do
      tree
      |> flatten_tree()
      |> Enum.find(&Enum.any?(&1.rows, fn row ->
        row.membership.profile_id == profile_id and
          row.membership.role in [:leader, :sub_leader, :coordinator]
      end))
      |> case do
        nil -> nil
        node -> node.group.id
      end
    end
  end

  defp flatten_tree(tree), do: Enum.flat_map(tree, &[&1 | flatten_tree(&1.children)])

  defp hoist_led_group(tree, nil), do: tree

  defp hoist_led_group(tree, led_group_id) do
    case Enum.split_with(tree, &(&1.group.id == led_group_id)) do
      {[], _} ->
        Enum.map(tree, fn node ->
          Map.update!(node, :children, &hoist_led_group(&1, led_group_id))
        end)

      {[led], rest} ->
        [led | rest]
    end
  end

  defp format_percent(nil), do: "—"
  defp format_percent(percent), do: "#{percent}%"

  defp format_delta(nil), do: nil
  defp format_delta(delta) when delta > 0, do: {"↑ #{trunc(delta)} pts", "text-success"}
  defp format_delta(delta) when delta < 0, do: {"↓ #{abs(trunc(delta))} pts", "text-error"}
  defp format_delta(_), do: nil

  defp average_coverage(weeks) do
    percents = weeks |> Enum.map(& &1.coverage_percent) |> Enum.reject(&is_nil/1)

    case percents do
      [] -> nil
      _ -> Float.round(Enum.sum(percents) / length(percents), 1)
    end
  end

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

  defp reason_label(:illness), do: "Enfermedad"
  defp reason_label(:travel), do: "Viaje"
  defp reason_label(:work_or_study), do: "Trabajo / estudio"
  defp reason_label(:family), do: "Familia"
  defp reason_label(:other), do: "Otro"
  defp reason_label(_), do: "Desconocido"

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

  defp count_nodes(tree), do: Enum.reduce(tree, length(tree), &(&2 + count_nodes(&1.children)))

  def render(assigns) do
    assigns =
      assigns
      |> assign(:scope_name, EventScope.scope_name(assigns.event))
      |> assign(:multiple_groups?, count_nodes(assigns.group_tree) > 1)

    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title={@event.title || @scope_name}>
      <div class="flex items-center justify-between mb-6">
        <p class="text-sm opacity-70">
          Panel de asistencia — {@event.title || @scope_name}
          <span class="opacity-60">· {@scope_name}</span>
        </p>
        <div class="flex gap-2">
          <.link :if={@event.group_id} navigate={~p"/groups/#{@event.group_id}/members"} class="link text-sm">Miembros</.link>
          <.link navigate={~p"/events/#{@event.id}/attendance"} class="link text-sm">Tomar asistencia</.link>
        </div>
      </div>

      <div class="grid grid-cols-2 lg:grid-cols-5 gap-4 mb-6">
        <div class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body p-4">
            <p class="text-xs uppercase opacity-60">Asistencia promedio</p>
            <p class="text-2xl font-bold">{format_percent(@report.average_percent)}</p>
            <p class="text-xs opacity-60 flex items-center gap-1">
              últimas {length(@report.weeks)} semanas
              <% delta_info = format_delta(@report.period_delta) %>
              <span :if={delta_info} class={"font-medium #{elem(delta_info, 1)}"}>
                {elem(delta_info, 0)}
              </span>
            </p>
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
            <p class="text-xs uppercase opacity-60">Cobertura de registro</p>
            <p class="text-2xl font-bold">{format_percent(average_coverage(@report.weeks))}</p>
            <p class="text-xs opacity-60">asistencias marcadas</p>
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

      <div :if={@multiple_groups?} class="card bg-base-100 shadow-sm border border-base-300 mb-6">
        <div class="overflow-x-auto">
          <table class="table">
            <thead>
              <tr>
                <th>Grupo</th>
                <th>Líder</th>
                <th>Promedio</th>
                <th>Presente</th>
                <th>Ausente</th>
                <th>Justificado</th>
                <th>Sin registrar</th>
              </tr>
            </thead>
            <tbody>
              <.group_rollup_rows nodes={@group_tree} depth={0} />
            </tbody>
          </table>
        </div>
      </div>

      <div :if={@multiple_groups?}>
        <.group_section :for={node <- @group_tree} node={node} weeks={@report.weeks} />
      </div>

      <div :if={!@multiple_groups?} class="card bg-base-100 shadow-sm border border-base-300">
        <.member_table rows={@report.rows} weeks={@report.weeks} />

        <p :if={@report.rows == []} class="text-sm opacity-70 p-4">
          Este grupo todavía no tiene miembros activos.
        </p>
      </div>

      <div :if={@report.alerts != []} class="card bg-base-100 shadow-sm border border-base-300 mt-6">
        <div class="card-body">
          <h2 class="card-title text-base">Alertas</h2>
          <ul class="text-sm divide-y divide-base-200">
            <li :for={alert <- @report.alerts} class="py-2 flex items-center gap-2">
              <span class="inline-block w-2 h-2 rounded-full bg-error shrink-0"></span>
              <span>
                {alert.membership.profile.name}
                <span :if={alert.reason == :low_attendance} class="opacity-70">
                  — por debajo del {trunc(65)}% de asistencia en este evento
                </span>
                <span :if={alert.reason == :cross_event_absence} class="opacity-70">
                  — {alert.streak} semanas consecutivas con ausencias en todos los eventos
                </span>
              </span>
            </li>
          </ul>
        </div>
      </div>

      <div :if={map_size(@report.absence_reasons) > 0} class="card bg-base-100 shadow-sm border border-base-300 mt-6">
        <div class="card-body">
          <h2 class="card-title text-base">Razones de ausencia</h2>
          <div class="flex flex-wrap gap-3 text-sm">
            <div :for={{reason, count} <- Enum.sort_by(@report.absence_reasons, fn {_, c} -> c end, :desc)}
                 class="flex items-center gap-1">
              <span class="font-semibold">{count}</span>
              <span class="opacity-70">{reason_label(reason)}</span>
            </div>
          </div>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end

  attr :nodes, :list, required: true
  attr :depth, :integer, required: true

  defp group_rollup_rows(assigns) do
    ~H"""
    <%= for node <- @nodes do %>
      <tr>
        <td class="font-medium" style={"padding-left: #{1 + @depth * 1.5}rem"}>{node.group.name}</td>
        <td>{node.leader_name || "—"}</td>
        <td>
          <% {label, class} = health_label(node.average_percent) %>
          <span class={"badge badge-sm #{class}"}>{label}</span>
        </td>
        <td>{node.present} / {length(node.rows)}</td>
        <td>{node.absent}</td>
        <td>{node.justified}</td>
        <td>{node.unmarked}</td>
      </tr>
      <.group_rollup_rows nodes={node.children} depth={@depth + 1} />
    <% end %>
    """
  end

  attr :node, :map, required: true
  attr :weeks, :list, required: true

  defp group_section(assigns) do
    ~H"""
    <div :if={@node.rows != []} class="card bg-base-100 shadow-sm border border-base-300 mb-6">
      <div class="card-body pb-2">
        <h2 class="card-title text-base">
          {@node.group.name}
          <span :if={@node.leader_name} class="text-sm font-normal opacity-60">· {@node.leader_name}</span>
        </h2>
      </div>
      <.member_table rows={@node.rows} weeks={@weeks} />
    </div>

    <div :for={child <- @node.children} class="ml-6">
      <.group_section node={child} weeks={@weeks} />
    </div>
    """
  end

  attr :rows, :list, required: true
  attr :weeks, :list, required: true

  defp member_table(assigns) do
    ~H"""
    <div class="overflow-x-auto">
      <table class="table">
        <thead>
          <tr>
            <th>Miembro</th>
            <th>Presente</th>
            <th>Última reunión</th>
            <th>Tendencia ({length(@weeks)} sem.)</th>
            <th>Racha global</th>
            <th>Estado</th>
          </tr>
        </thead>
        <tbody>
          <tr :for={row <- @rows}>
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
              <span
                :if={row.cross_event_streak >= 3}
                class="badge badge-sm badge-error"
                title="Semanas consecutivas con ausencias en todos sus eventos"
              >
                {row.cross_event_streak} sem.
              </span>
              <span
                :if={row.cross_event_streak == 2}
                class="badge badge-sm badge-warning"
                title="Semanas consecutivas con ausencias en todos sus eventos"
              >
                {row.cross_event_streak} sem.
              </span>
              <span :if={row.cross_event_streak < 2} class="opacity-30 text-xs">—</span>
            </td>
            <td>
              <% {label, class} = health_label(row.percent) %>
              <span class={"badge badge-sm #{class}"}>{label}</span>
            </td>
          </tr>
        </tbody>
      </table>
    </div>
    """
  end
end
