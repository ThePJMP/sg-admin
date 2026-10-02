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
  alias SgAdmin.Groups.{AttendanceThresholds, EventAttendanceReport}
  alias SgAdminWeb.Helpers.EventScope

  def mount(%{"id" => event_id}, _session, socket) do
    actor = socket.assigns.current_user
    event = Groups.get_event!(event_id, actor: actor, load: [:group, :organization])
    ensure_meeting_exists(event, actor)

    {:ok,
     assign(socket,
       event: event,
       page_title: "Panel — #{event.title || EventScope.scope_name(event)}"
     )}
  end

  def handle_params(params, _uri, socket) do
    actor = socket.assigns.current_user
    event = socket.assigns.event
    anchor = parse_anchor(params["week"])
    report = EventAttendanceReport.by_member(event, actor, anchor: anchor)
    led_group_id = actor_led_group_id(report.group_tree, actor)

    {:noreply,
     assign(socket,
       anchor: anchor,
       report: report,
       group_tree: hoist_led_group(report.group_tree, led_group_id)
     )}
  end

  defp parse_anchor(nil), do: Date.beginning_of_week(SgAdmin.LocalDate.today())

  defp parse_anchor(date_string) do
    case Date.from_iso8601(date_string) do
      {:ok, date} -> Date.beginning_of_week(date)
      {:error, _} -> Date.beginning_of_week(SgAdmin.LocalDate.today())
    end
  end

  defp anchor_path(event, date),
    do: ~p"/events/#{event.id}/dashboard?week=#{Date.to_iso8601(date)}"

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
      |> Enum.find(
        &Enum.any?(&1.rows, fn row ->
          row.membership.profile_id == profile_id and
            row.membership.role in [:leader, :sub_leader, :coordinator]
        end)
      )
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

  defp health_label(percent) do
    case AttendanceThresholds.status(percent) do
      :pending -> {"Pendiente", "badge-ghost"}
      :good -> {"#{percent}%", "badge-success"}
      :regular -> {"#{percent}%", "badge-warning"}
      :low -> {"#{percent}%", "badge-error"}
    end
  end

  defp reason_label(:illness), do: "Enfermedad"
  defp reason_label(:travel), do: "Viaje"
  defp reason_label(:work_or_study), do: "Trabajo / estudio"
  defp reason_label(:family), do: "Familia"
  defp reason_label(:other), do: "Otro"
  defp reason_label(_), do: "Desconocido"

  defp trend_points(statuses) do
    marked = Enum.reject(statuses, &(&1 in [:unmarked, :skipped]))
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
        |> Enum.map_join(" ", fn {v, i} ->
          "#{Float.round(i * step, 1)},#{height - v * height}"
        end)
    end
  end

  defp trend_delta(statuses) do
    marked = Enum.reject(statuses, &(&1 in [:unmarked, :skipped]))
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

  # Returns [{week_date, attendance_percent | nil, present_count, marked_count}, ...]
  # for the group as a whole, one entry per week in report.weeks order (oldest to newest).
  defp weekly_group_percents(report) do
    Enum.with_index(report.weeks)
    |> Enum.map(fn {week, idx} ->
      statuses_this_week =
        report.rows
        |> Enum.map(fn row -> Enum.at(row.statuses, idx) end)
        |> Enum.reject(&(&1 in [:unmarked, :skipped]))

      present = Enum.count(statuses_this_week, &(&1 == :present))
      marked = length(statuses_this_week)

      percent =
        case marked do
          0 -> nil
          _ -> Float.round(present / marked * 100, 1)
        end

      {week.date, percent, present, marked}
    end)
  end

  # The most recent week in the (possibly anchored) report window — i.e. the
  # week currently being viewed.
  defp current_week_stats(report) do
    case weekly_group_percents(report) do
      [] -> {nil, nil, 0, 0}
      list -> List.last(list)
    end
  end

  defp count_nodes(tree), do: Enum.reduce(tree, length(tree), &(&2 + count_nodes(&1.children)))

  # The visitor tile reused the literal words "esta semana" regardless of
  # which week the `?week=` param had navigated to, so browsing history
  # kept claiming a past week was the current one. This grounds the label
  # in the week actually on screen.
  defp week_context_label(display_week) do
    if Date.compare(display_week, Date.beginning_of_week(SgAdmin.LocalDate.today())) == :eq do
      "esta semana"
    else
      "semana del #{Calendar.strftime(display_week, "%d/%m")}"
    end
  end

  def render(assigns) do
    current_week = current_week_stats(assigns.report)

    assigns =
      assigns
      |> assign(:scope_name, EventScope.scope_name(assigns.event))
      |> assign(:multiple_groups?, count_nodes(assigns.group_tree) > 1)
      |> assign(:current_week, current_week)
      |> assign(:display_week, elem(current_week, 0) || assigns.anchor)

    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title={@event.title || @scope_name}
    >
      <div class="flex items-center justify-between mb-6">
        <p class="text-sm opacity-70">
          Panel de asistencia — {@event.title || @scope_name}
          <span>· {@scope_name}</span>
          <span :if={@event.defines_presence?} class="badge badge-sm badge-primary ml-1">
            define presencia
          </span>
        </p>
        <div class="flex gap-2">
          <.link
            :if={@event.group_id}
            navigate={~p"/groups/#{@event.group_id}/members"}
            class="link text-sm"
          >Miembros</.link>
          <.link navigate={~p"/events/#{@event.id}/attendance"} class="link text-sm">Tomar asistencia</.link>
        </div>
      </div>

      <div class="flex items-center justify-end gap-2 mb-4 text-sm">
        <span class="opacity-70">Semana:</span>
        <.link patch={anchor_path(@event, Date.add(@display_week, -7))} class="btn btn-ghost btn-xs">‹</.link>
        <span class="font-semibold tabular-nums">{Calendar.strftime(@display_week, "%d %b %Y")}</span>
        <.link patch={anchor_path(@event, Date.add(@display_week, 7))} class="btn btn-ghost btn-xs">›</.link>
      </div>

      <div class={[
        "grid grid-cols-2 gap-4 mb-6",
        if(@event.allow_visitors?, do: "lg:grid-cols-6", else: "lg:grid-cols-5")
      ]}>
        <div class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body p-4">
            <.metric_label
              text="Asistencia promedio"
              tip={"Promedio del % de asistencia de cada miembro por separado en las últimas #{length(@report.weeks)} semanas (no presentes÷marcados del total)."}
            />
            <p class="text-2xl font-bold">{format_percent(@report.average_percent)}</p>
            <p class="text-xs flex items-center gap-1">
              <span class="opacity-70">últimas {length(@report.weeks)} semanas</span>
              <% delta_info =
                format_delta(@report.period_delta) %>
              <span :if={delta_info} class={"font-medium #{elem(delta_info, 1)}"}>
                {elem(delta_info, 0)}
              </span>
            </p>
          </div>
        </div>

        <div class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body p-4">
            <p class="text-xs uppercase opacity-70">Miembros en alerta</p>
            <p class="text-2xl font-bold">{length(@report.alerts)}</p>
            <p class="text-xs opacity-70">atención requerida</p>
          </div>
        </div>

        <div class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body p-4">
            <% {week_date, week_percent, present, marked} = @current_week %>
            <p class="text-xs uppercase opacity-70">Asistencia de la semana</p>
            <p class="text-2xl font-bold">{format_percent(week_percent)}</p>
            <p class="text-xs opacity-70">
              <%= if marked > 0 do %>
                {present}/{marked} presentes
              <% else %>
                sin datos
              <% end %>
              <%= if week_date do %>
                · {Calendar.strftime(week_date, "%d/%m")}
              <% end %>
            </p>
          </div>
        </div>

        <div class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body p-4">
            <.metric_label
              text="Cobertura de registro"
              tip="% de membresías con un estado marcado (presente, ausente o justificado) en cada reunión. Mide si se tomó lista, no si asistieron."
            />
            <p class="text-2xl font-bold">{format_percent(average_coverage(@report.weeks))}</p>
            <p class="text-xs opacity-70">asistencias marcadas</p>
          </div>
        </div>

        <div class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body p-4">
            <p class="text-xs uppercase opacity-70">Miembros</p>
            <p class="text-2xl font-bold">{active_member_count(@report)}</p>
            <p class="text-xs opacity-70">activos</p>
          </div>
        </div>

        <div :if={@event.allow_visitors?} class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body p-4">
            <p class="text-xs uppercase opacity-70">Invitados</p>
            <p class="text-2xl font-bold">{@report.current_week_visitor_count}</p>
            <p class="text-xs opacity-70">{week_context_label(@display_week)}</p>
          </div>
        </div>
      </div>

      <.weekly_trend_chart report={@report} />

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
                <th :if={@event.allow_visitors?}>Invitados</th>
              </tr>
            </thead>
            <tbody>
              <.group_rollup_rows
                nodes={@group_tree}
                depth={0}
                show_visitors?={@event.allow_visitors?}
              />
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
                <span>{alert.membership.profile.name}</span>
                <span :if={alert.reason == :low_attendance} class="opacity-70">
                  — {alert.percent}% de asistencia en este evento (bajo el {trunc(
                    AttendanceThresholds.low_attendance_threshold()
                  )}%)
                </span>
                <span :if={alert.reason == :cross_event_absence} class="opacity-70">
                  — {alert.streak} semanas consecutivas con ausencias en todos los eventos
                </span>
              </span>
            </li>
          </ul>
        </div>
      </div>

      <div
        :if={map_size(@report.absence_reasons) > 0}
        class="card bg-base-100 shadow-sm border border-base-300 mt-6"
      >
        <div class="card-body">
          <h2 class="card-title text-base">Razones de ausencia</h2>
          <div class="flex flex-wrap gap-3 text-sm">
            <div
              :for={
                {reason, count} <- Enum.sort_by(@report.absence_reasons, fn {_, c} -> c end, :desc)
              }
              class="flex items-center gap-1"
            >
              <span class="font-semibold">{count}</span>
              <span class="opacity-70">{reason_label(reason)}</span>
            </div>
          </div>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end

  attr :text, :string, required: true
  attr :tip, :string, default: nil
  attr :tip_position, :string, default: "tooltip-top"

  # A stat-tile label with an optional hover tooltip explaining how that
  # figure is calculated. Several tiles on this dashboard compute
  # "average attendance" differently (per-member average vs. total
  # presentes÷marcados for a week), which is easy to misread as
  # inconsistent data unless the method is spelled out.
  #
  # Defaults to opening upward: daisyUI's `.card` sets `position: relative`
  # with no z-index, so a sideways tooltip bubble that spills into a
  # sibling card gets painted underneath that card's opaque background
  # instead of over it — a stacking issue no z-index on the tooltip itself
  # can fix, since the sibling card never establishes its own stacking
  # context to be out-ranked. Opening into the clear space above/below the
  # grid sidesteps the problem instead of fighting it.
  defp metric_label(assigns) do
    ~H"""
    <p class="text-xs uppercase opacity-70 flex items-center gap-1">
      {@text}
      <span :if={@tip} class={["tooltip", @tip_position, "normal-case font-normal"]} data-tip={@tip}>
        <svg
          xmlns="http://www.w3.org/2000/svg"
          viewBox="0 0 24 24"
          fill="currentColor"
          class="w-3 h-3 opacity-50 cursor-help shrink-0"
        >
          <path
            fill-rule="evenodd"
            d="M2.25 12c0-5.385 4.365-9.75 9.75-9.75s9.75 4.365 9.75 9.75-4.365 9.75-9.75 9.75S2.25 17.385 2.25 12Zm8.706-1.442c1.146-.573 2.437.463 2.126 1.706l-.709 2.836.042-.02a.75.75 0 0 1 .67 1.34l-.04.022c-1.147.573-2.438-.463-2.127-1.706l.71-2.836-.042.02a.75.75 0 1 1-.671-1.34l.041-.022ZM12 9a.75.75 0 1 0 0-1.5.75.75 0 0 0 0 1.5Z"
            clip-rule="evenodd"
          />
        </svg>
      </span>
    </p>
    """
  end

  attr :nodes, :list, required: true
  attr :depth, :integer, required: true
  attr :show_visitors?, :boolean, default: false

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
        <td :if={@show_visitors?}>{node.visitor_count}</td>
      </tr>
      <.group_rollup_rows nodes={node.children} depth={@depth + 1} show_visitors?={@show_visitors?} />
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
          <span :if={@node.leader_name} class="text-sm font-normal opacity-70">· {@node.leader_name}</span>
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
              <span>{row.membership.profile.name}</span>
              <span :if={row.membership.role == :leader} class="badge badge-sm ml-1">líder</span>
            </td>
            <td>
              <span :if={row.meeting_count > 0}>{row.present_count} / {row.meeting_count}</span>
              <span :if={row.meeting_count == 0} class="opacity-70">Sin registrar</span>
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
                    class={
                      if(is_number(trend_delta(row.statuses)) && trend_delta(row.statuses) < 0,
                        do: "text-error",
                        else: "text-success"
                      )
                    }
                  />
                </svg>
                <span
                  :if={trend_delta(row.statuses)}
                  class={"text-xs #{if trend_delta(row.statuses) < 0, do: "text-error", else: "text-success"}"}
                >
                  {if trend_delta(row.statuses) > 0, do: "+"}{trunc(trend_delta(row.statuses))} pts
                </span>
              </div>
              <span :if={!trend_points(row.statuses)} class="opacity-70 text-xs">Sin datos</span>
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
              <span :if={row.cross_event_streak < 2} class="opacity-70 text-xs">—</span>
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

  # Reference lines/labels for the trend chart's Y axis. Drawing these
  # explicitly (rather than leaving the axis implicit) is what lets a
  # viewer judge how big a gap between two dots actually is — without
  # them the chart's non-zero-feeling vertical layout (see `dot_bottom/1`)
  # can make a 75%→95% swing look far more dramatic than 20 points.
  @axis_marks [
    {"100%", 100.0},
    {"80%", AttendanceThresholds.good_threshold()},
    {"65%", AttendanceThresholds.regular_threshold()},
    {"0%", 0.0}
  ]

  attr :report, :map, required: true

  defp weekly_trend_chart(assigns) do
    weekly_percents = weekly_group_percents(assigns.report)

    assigns =
      assigns
      |> assign(:weekly_percents, weekly_percents)
      |> assign(:trend_path, weekly_trend_path(weekly_percents))
      |> assign(:axis_marks, @axis_marks)

    ~H"""
    <div
      :if={length(@report.weeks) >= 2}
      class="card bg-base-100 shadow-sm border border-base-300 mb-6"
    >
      <div class="card-body p-4">
        <.metric_label
          text="Tendencia semanal del grupo"
          tip="Cada punto es presentes÷marcados de esa semana entre todos los miembros (distinto del promedio por miembro de la tarjeta 'Asistencia promedio')."
          tip_position="tooltip-bottom"
        />
        <p :if={length(@report.weeks) < 3} class="text-xs text-warning mb-2">
          Solo {length(@report.weeks)} semanas con datos — insuficiente para leer una tendencia (mínimo 3).
        </p>
        <div class="flex gap-2 mt-3 pt-6 pb-2">
          <div class="relative h-24 w-8 shrink-0 text-right">
            <span
              :for={{label, pct} <- @axis_marks}
              class="absolute right-0 -translate-y-1/2 text-[9px] tabular-nums opacity-70"
              style={"bottom: #{dot_bottom(pct)}%"}
            >
              {label}
            </span>
          </div>
          <div class="relative flex-1 flex gap-1 h-24">
            <div class="absolute inset-0 pointer-events-none">
              <div
                :for={{_label, pct} <- @axis_marks}
                class="absolute inset-x-0 border-t border-dashed border-base-content/10"
                style={"bottom: #{dot_bottom(pct)}%"}
              />
            </div>
            <svg
              class="absolute inset-0 w-full h-full pointer-events-none"
              viewBox="0 0 100 100"
              preserveAspectRatio="none"
            >
              <path
                :if={@trend_path != ""}
                d={@trend_path}
                fill="none"
                stroke="currentColor"
                stroke-width="2"
                vector-effect="non-scaling-stroke"
                class="text-base-content/25"
              />
            </svg>
            <%= for {date, pct, present, marked} <- @weekly_percents do %>
              <div class="flex-1 relative">
                <span
                  class="absolute left-1/2 -translate-x-1/2 text-[10px] font-medium tabular-nums whitespace-nowrap opacity-70"
                  style={"bottom: calc(#{dot_bottom(pct)}% + 10px)"}
                >
                  {if pct, do: "#{present}/#{marked}", else: "s/d"}
                </span>
                <div
                  class={[
                    "absolute left-1/2 w-2.5 h-2.5 rounded-full ring-2 ring-base-100 -translate-x-1/2 translate-y-1/2",
                    dot_color(pct)
                  ]}
                  style={"bottom: #{dot_bottom(pct)}%"}
                  title={"#{Date.to_string(date)}: #{if pct, do: "#{present}/#{marked} presentes (#{pct}%)", else: "sin datos"}"}
                />
              </div>
            <% end %>
          </div>
        </div>
        <div class="flex gap-1 mt-1 pl-10">
          <span
            :for={{date, _pct, _present, _marked} <- @weekly_percents}
            class="flex-1 text-center text-[10px] opacity-70 tabular-nums"
          >
            {Calendar.strftime(date, "%d/%m")}
          </span>
        </div>
        <div class="flex items-center gap-4 mt-2 text-xs opacity-70">
          <span class="flex items-center gap-1">
            <span class="inline-block w-2.5 h-2.5 rounded-full bg-success opacity-80" /> ≥ 80%
          </span>
          <span class="flex items-center gap-1">
            <span class="inline-block w-2.5 h-2.5 rounded-full bg-warning opacity-80" /> 65–79%
          </span>
          <span class="flex items-center gap-1">
            <span class="inline-block w-2.5 h-2.5 rounded-full bg-error opacity-80" /> &lt; 65%
          </span>
          <span class="flex items-center gap-1">
            <span class="inline-block w-2.5 h-2.5 rounded-full bg-base-300" /> Sin datos
          </span>
        </div>
      </div>
    </div>
    """
  end

  # Builds an SVG path (0-100 coordinate space) connecting known weekly
  # percents in order, breaking the line rather than bridging across weeks
  # with no data.
  defp weekly_trend_path(weekly_percents) do
    n = length(weekly_percents)

    weekly_percents
    |> Enum.with_index()
    |> Enum.reduce({[], false}, fn
      {{_date, nil, _present, _marked}, _i}, {segments, _connected?} ->
        {segments, false}

      {{_date, pct, _present, _marked}, i}, {segments, connected?} ->
        x = Float.round((i + 0.5) / n * 100, 2)
        y = Float.round(100 - dot_bottom(pct), 2)
        command = if connected?, do: "L", else: "M"
        {["#{command} #{x} #{y}" | segments], true}
    end)
    |> elem(0)
    |> Enum.reverse()
    |> Enum.join(" ")
  end

  # True linear 0-100 mapping so the 100/80/65/0 axis labels sit at
  # evenly-proportional heights instead of crowding into the top third of
  # the chart (the old 8-63% compressed range put the 100/80/65 lines
  # within ~10px of each other while leaving the bottom two-thirds empty).
  # "Sin datos" sits just below the 0% line, in the padding reserved by
  # the chart row's `pb-2`, so it never collides with a real 0% value.
  defp dot_bottom(nil), do: -6.0
  defp dot_bottom(pct), do: pct

  defp dot_color(percent) do
    case AttendanceThresholds.status(percent) do
      :pending -> "bg-base-300"
      :good -> "bg-success opacity-80"
      :regular -> "bg-warning opacity-80"
      :low -> "bg-error opacity-80"
    end
  end
end
