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

  alias SgAdmin.FollowUp.TargetFeed
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{AttendanceThresholds, EventAttendanceReport}
  alias SgAdmin.Groups.EventScope
  alias SgAdminWeb.ActivityFeedComponents
  alias SgAdminWeb.EventDashboardComponents

  def mount(%{"id" => event_id}, _session, socket) do
    actor = socket.assigns.current_user
    event = Groups.get_event!(event_id, actor: actor, load: [:group, :organization])
    ensure_meeting_exists(event, actor)

    {:ok,
     assign(socket,
       event: event,
       feed: TargetFeed.for_event(event, actor),
       feed_visible?: TargetFeed.visible?(actor, event.group_id),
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
    profile_id = SgAdmin.Accounts.Checks.ActorProfile.id(actor)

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

  defp reason_label(:illness), do: "Enfermedad"
  defp reason_label(:travel), do: "Viaje"
  defp reason_label(:work_or_study), do: "Trabajo / estudio"
  defp reason_label(:family), do: "Familia"
  defp reason_label(:other), do: "Otro"
  defp reason_label(_), do: "Desconocido"

  defp active_member_count(report), do: length(report.rows)

  # The most recent week in the (possibly anchored) report window — i.e. the
  # week currently being viewed.
  defp current_week_stats(report) do
    case EventDashboardComponents.weekly_group_percents(report) do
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
            <EventDashboardComponents.metric_label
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
            <EventDashboardComponents.metric_label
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

      <EventDashboardComponents.weekly_trend_chart report={@report} />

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
              <EventDashboardComponents.group_rollup_rows
                nodes={@group_tree}
                depth={0}
                show_visitors?={@event.allow_visitors?}
              />
            </tbody>
          </table>
        </div>
      </div>

      <div :if={@multiple_groups?}>
        <EventDashboardComponents.group_section
          :for={node <- @group_tree}
          node={node}
          weeks={@report.weeks}
        />
      </div>

      <div :if={!@multiple_groups?} class="card bg-base-100 shadow-sm border border-base-300">
        <EventDashboardComponents.member_table rows={@report.rows} weeks={@report.weeks} />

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
      <ActivityFeedComponents.activity_feed :if={@feed_visible?} activities={@feed} />
    </Layouts.dashboard>
    """
  end
end
