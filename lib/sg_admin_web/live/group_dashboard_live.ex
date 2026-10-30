defmodule SgAdminWeb.GroupDashboardLive do
  @moduledoc """
  Panel de un `Group`: KPIs cross-event, tarjeta por evento con resumen
  rápido, lista de alertas y accesos directos (tomar asistencia, miembros,
  subgrupos). Complementa a `EventDashboardLive` (que va evento por evento
  con el desglose por semana) ofreciendo una vista del grupo como unidad.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.FollowUp.TargetFeed
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{AttendanceThresholds, EventAttendanceReport}
  alias SgAdminWeb.ActivityFeedComponents
  alias SgAdminWeb.Components.GroupSwitcher
  alias SgAdminWeb.GroupDashboardComponents
  alias SgAdmin.Groups.EventScope
  alias SgAdmin.Groups.TrackedEvents
  alias SgAdminWeb.Helpers.GroupTrackedEvents

  def handle_event("open_group_switcher", _params, socket) do
    {:noreply, assign(socket, group_switcher_open: true)}
  end

  def handle_event("close_group_switcher", _params, socket) do
    {:noreply, assign(socket, group_switcher_open: false)}
  end

  # Enlace de alta pública (ETAPA_9.md §5e) — mismo botón sirve para
  # generar el primero y para regenerar uno existente (invalida el
  # anterior).
  def handle_event("rotate_signup_token", _params, socket) do
    actor = socket.assigns.current_user

    case Groups.rotate_group_signup_token(socket.assigns.group, actor: actor) do
      {:ok, group} -> {:noreply, assign(socket, group: group)}
      {:error, _} -> {:noreply, put_flash(socket, :error, "No se pudo generar el enlace.")}
    end
  end

  def handle_event("clear_signup_token", _params, socket) do
    actor = socket.assigns.current_user

    case Groups.clear_group_signup_token(socket.assigns.group, actor: actor) do
      {:ok, group} -> {:noreply, assign(socket, group: group)}
      {:error, _} -> {:noreply, put_flash(socket, :error, "No se pudo desactivar el enlace.")}
    end
  end

  def mount(%{"id" => group_id}, _session, socket) do
    actor = socket.assigns.current_user
    group = Groups.get_group!(group_id, actor: actor)

    member_count =
      Groups.list_group_memberships!(
        actor: actor,
        query: [
          filter: [group_id: group.id, active: true, approval_status: :approved, kind: :member]
        ]
      )
      |> length()

    {events, shared_event_ids} = TrackedEvents.resolve(group, actor)

    event_summaries =
      Enum.map(events, fn event ->
        event = Ash.load!(event, [:group, :organization], actor: actor, authorize?: false)
        report = EventAttendanceReport.by_member(event, actor)
        group_rows = Enum.filter(report.rows, &(&1.membership.group_id == group.id))
        build_event_summary(event, report, group_rows, shared_event_ids, group)
      end)

    all_alerts =
      event_summaries
      |> Enum.flat_map(& &1.alerts)
      |> Enum.uniq_by(& &1.membership.profile_id)
      |> Enum.sort_by(& &1.percent)

    avg_across_events =
      event_summaries
      |> Enum.map(& &1.average_percent)
      |> Enum.reject(&is_nil/1)
      |> case do
        [] -> nil
        percents -> Float.round(Enum.sum(percents) / length(percents), 1)
      end

    {:ok,
     assign(socket,
       group: group,
       member_count: member_count,
       event_summaries: event_summaries,
       all_alerts: all_alerts,
       feed: TargetFeed.for_group(group, actor),
       feed_visible?: TargetFeed.visible?(actor, group.id),
       avg_across_events: avg_across_events,
       switcher_rows: switcher_rows(actor, group.id),
       group_switcher_open: false,
       page_title: "Panel — #{group.name}"
     )}
  end

  # Todo el subárbol que el actor gestiona (`GroupSwitcher`) — grupos que
  # lidera directamente más sus descendientes, igual que
  # `ActorManagesProfileGroups`/`FollowUpOwnerInScope` — no solo liderazgo
  # directo, si no el grupo que se está viendo (gestionado como ancestro,
  # p. ej. marcando en nombre de un sub-líder) desaparecería del switcher.
  # Siempre incluye el grupo actual, aunque quede fuera del subárbol
  # gestionado (p. ej. un admin entrando directo por URL).
  # Sin estado de asistencia, que no aplica aquí; ver el módulo del componente.
  defp switcher_rows(actor, current_group_id) do
    profile_id = SgAdmin.Accounts.Checks.ActorProfile.id(actor)

    group_ids =
      [
        current_group_id
        | SgAdmin.Groups.Checks.ActorManagesMembershipGroup.managed_group_ids(profile_id)
      ]
      |> Enum.uniq()

    Groups.list_groups!(actor: actor, query: [filter: [id: [in: group_ids]]])
    |> Enum.map(fn group ->
      %{
        group_id: group.id,
        name: group.name,
        leader_name: nil,
        status: nil,
        path: ~p"/groups/#{group.id}/dashboard"
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  defp build_event_summary(event, report, group_rows, shared_event_ids, group) do
    %{
      event: event,
      weeks: report.weeks,
      rows: group_rows,
      average_percent: average(group_rows),
      alerts: alerts(group_rows),
      weekly_percents: weekly_group_percents(group_rows),
      last_present: Enum.count(group_rows, &(&1.last_status == :present)),
      last_absent: Enum.count(group_rows, &(&1.last_status == :absent)),
      last_unmarked: Enum.count(group_rows, &(&1.last_status in [:unmarked, nil])),
      attendance_path: GroupTrackedEvents.attendance_path(event, group, shared_event_ids),
      dashboard_path: ~p"/events/#{event.id}/dashboard",
      scope_name: EventScope.scope_name(event)
    }
  end

  defp weekly_group_percents(rows) do
    week_count = rows |> Enum.map(&length(&1.statuses)) |> Enum.max(fn -> 0 end)

    Enum.map(0..(week_count - 1)//1, fn idx ->
      statuses =
        rows
        |> Enum.map(&Enum.at(&1.statuses, idx))
        |> Enum.reject(&(&1 in [:unmarked, :skipped]))

      case statuses do
        [] -> nil
        marked -> Float.round(Enum.count(marked, &(&1 == :present)) / length(marked) * 100, 1)
      end
    end)
  end

  defp sparkline_points([]), do: nil

  defp sparkline_points(percents) do
    pairs = percents |> Enum.with_index() |> Enum.reject(fn {p, _} -> is_nil(p) end)

    case pairs do
      [] ->
        nil

      [{pct, _}] ->
        y = trunc(24 - pct / 100 * 24)
        "0,#{y} 80,#{y}"

      _ ->
        count = length(pairs)

        Enum.map_join(pairs, " ", fn {pct, i} ->
          x = Float.round(i * 80 / (count - 1), 1)
          y = Float.round(24 - pct / 100 * 24, 1)
          "#{x},#{y}"
        end)
    end
  end

  defp sparkline_trend(percents) do
    marked = Enum.reject(percents, &is_nil/1)
    half = div(length(marked), 2)

    case marked do
      list when length(list) < 2 ->
        :neutral

      list ->
        avg = fn xs -> Enum.sum(xs) / length(xs) end
        {first, second} = Enum.split(list, half)
        if avg.(second) >= avg.(first), do: :up, else: :down
    end
  end

  defp average(rows) do
    percents = rows |> Enum.map(& &1.percent) |> Enum.reject(&is_nil/1)

    case percents do
      [] -> nil
      _ -> Float.round(Enum.sum(percents) / length(percents), 1)
    end
  end

  defp alerts(rows) do
    rows
    |> Enum.filter(&AttendanceThresholds.low_attendance?(&1.percent))
    |> Enum.map(&%{membership: &1.membership, reason: :low_attendance, percent: &1.percent})
    |> Enum.sort_by(& &1.percent)
  end

  defp format_percent(nil), do: "—"
  defp format_percent(percent), do: "#{percent}%"

  defp health_label(percent) do
    case AttendanceThresholds.status(percent) do
      :pending -> {"Pendiente", "badge-ghost"}
      :good -> {"#{percent}%", "badge-success"}
      :regular -> {"#{percent}%", "badge-warning"}
      :low -> {"#{percent}%", "badge-error"}
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title={@group.name}
      back={~p"/"}
    >
      <div class="-m-4 flex min-h-[calc(100vh-3.5rem)] lg:-m-[22px]">
        <GroupSwitcher.aside rows={@switcher_rows} current_group_id={@group.id} />

        <div class="min-w-0 flex-1 overflow-y-auto p-4 lg:p-[22px]">
          <div class="mb-6 flex flex-wrap items-center justify-between gap-2">
            <div class="flex items-center gap-2">
              <GroupSwitcher.mobile_trigger rows={@switcher_rows} current_group_name={@group.name} />
              <p class="text-sm opacity-70">Panel del grupo · {@group.name}</p>
            </div>
            <div class="flex gap-3">
              <.link navigate={~p"/groups/#{@group.id}/members"} class="link text-sm">
                Miembros
              </.link>
              <.link navigate={~p"/groups/#{@group.id}/attendance"} class="link text-sm">
                Tomar asistencia
              </.link>
            </div>
          </div>

          <%!-- Enlace de alta pública (ETAPA_9.md §5e) --%>
          <div
            :if={!match?(%Ash.ForbiddenField{}, @group.public_signup_token)}
            class="card bg-base-100 shadow-sm border border-base-300 mb-6"
          >
            <div class="card-body p-4">
              <h2 class="text-xs uppercase opacity-70">Enlace de alta pública</h2>
              <p :if={!@group.public_signup_token} class="text-sm opacity-70">
                Sin enlace activo — genera uno para que las visitas se registren solas.
              </p>
              <div :if={@group.public_signup_token} class="flex flex-wrap items-center gap-2">
                <code class="rounded bg-base-200 px-2 py-1 text-xs break-all">
                  {url(~p"/signup/#{@group.public_signup_token}")}
                </code>
              </div>
              <div class="mt-2 flex gap-2">
                <button phx-click="rotate_signup_token" class="btn btn-xs">
                  {(@group.public_signup_token && "Regenerar") || "Generar enlace"}
                </button>
                <button
                  :if={@group.public_signup_token}
                  phx-click="clear_signup_token"
                  class="btn btn-xs btn-ghost"
                >
                  Desactivar
                </button>
              </div>
            </div>
          </div>

          <%!-- KPIs cross-event --%>
          <div class="grid grid-cols-2 lg:grid-cols-4 gap-4 mb-6">
            <div class="card bg-base-100 shadow-sm border border-base-300">
              <div class="card-body p-4">
                <p class="text-xs uppercase opacity-70">Asistencia promedio</p>
                <p class="text-2xl font-bold">{format_percent(@avg_across_events)}</p>
                <p class="text-xs opacity-70">entre todos los eventos</p>
              </div>
            </div>

            <div class="card bg-base-100 shadow-sm border border-base-300">
              <div class="card-body p-4">
                <p class="text-xs uppercase opacity-70">Miembros activos</p>
                <p class="text-2xl font-bold">{@member_count}</p>
                <p class="text-xs opacity-70">en este grupo</p>
              </div>
            </div>

            <div class="card bg-base-100 shadow-sm border border-base-300">
              <div class="card-body p-4">
                <p class="text-xs uppercase opacity-70">Miembros en alerta</p>
                <p class="text-2xl font-bold">{length(@all_alerts)}</p>
                <p class="text-xs opacity-70">atención requerida</p>
              </div>
            </div>

            <div class="card bg-base-100 shadow-sm border border-base-300">
              <div class="card-body p-4">
                <p class="text-xs uppercase opacity-70">Eventos seguidos</p>
                <p class="text-2xl font-bold">{length(@event_summaries)}</p>
                <p class="text-xs opacity-70">con registro de asistencia</p>
              </div>
            </div>
          </div>

          <%!-- Sin eventos --%>
          <p :if={@event_summaries == []} class="text-sm opacity-70 text-center py-8">
            Este grupo todavía no tiene eventos con seguimiento de asistencia.
          </p>

          <%!-- Tarjetas por evento --%>
          <div :if={@event_summaries != []} class="grid gap-4 mb-6">
            <div
              :for={summary <- @event_summaries}
              class="card bg-base-100 shadow-sm border border-base-300"
            >
              <div class="card-body p-4">
                <div class="flex items-start justify-between gap-4">
                  <div class="min-w-0">
                    <h2 class="font-semibold">
                      {summary.event.title || summary.scope_name}
                      <span
                        :if={summary.event.defines_presence?}
                        class="badge badge-sm badge-primary ml-1"
                      >
                        define presencia
                      </span>
                    </h2>
                    <p :if={summary.event.title} class="text-xs opacity-70">{summary.scope_name}</p>
                  </div>
                  <div class="flex items-center gap-3 shrink-0">
                    <svg
                      :if={sparkline_points(summary.weekly_percents)}
                      viewBox="0 0 80 24"
                      width="80"
                      height="24"
                      class="opacity-70"
                    >
                      <polyline
                        points={sparkline_points(summary.weekly_percents)}
                        fill="none"
                        stroke="currentColor"
                        stroke-width="2"
                        class={
                          if sparkline_trend(summary.weekly_percents) == :up,
                            do: "text-success",
                            else: "text-error"
                        }
                      />
                    </svg>
                    <% {label, class} = health_label(summary.average_percent) %>
                    <span class={"badge badge-sm #{class}"}>{label}</span>
                  </div>
                </div>

                <div class="mt-3 flex flex-wrap items-center gap-x-6 gap-y-1 text-sm">
                  <div>
                    <span class="font-semibold text-success">{summary.last_present}</span>
                    <span class="opacity-70"> presentes</span>
                  </div>
                  <div>
                    <span class="font-semibold text-error">{summary.last_absent}</span>
                    <span class="opacity-70"> ausentes</span>
                  </div>
                  <div :if={summary.last_unmarked > 0}>
                    <span class="font-semibold">{summary.last_unmarked}</span>
                    <span class="opacity-70"> sin registrar</span>
                  </div>
                  <p class="text-xs opacity-70">última reunión</p>
                </div>

                <details :if={summary.weeks != []} class="mt-3">
                  <summary class="link cursor-pointer text-sm">Matriz por semana</summary>
                  <div class="mt-3">
                    <GroupDashboardComponents.attendance_matrix
                      id={"matrix-#{summary.event.id}"}
                      weeks={summary.weeks}
                      rows={summary.rows}
                    />
                  </div>
                </details>

                <div class="flex gap-3 mt-3">
                  <.link navigate={summary.dashboard_path} class="link text-sm">Ver panel completo</.link>
                  <.link navigate={summary.attendance_path} class="link text-sm opacity-70">
                    Tomar asistencia
                  </.link>
                </div>
              </div>
            </div>
          </div>

          <ActivityFeedComponents.activity_feed :if={@feed_visible?} activities={@feed} />

          <%!-- Alertas cross-event --%>
          <div :if={@all_alerts != []} class="card bg-base-100 shadow-sm border border-base-300">
            <div class="card-body">
              <h2 class="card-title text-base">Alertas</h2>
              <ul class="text-sm divide-y divide-base-200">
                <li :for={alert <- @all_alerts} class="py-2 flex items-center gap-2">
                  <span class="inline-block w-2 h-2 rounded-full bg-error shrink-0"></span>
                  <span>
                    <span>{alert.membership.profile.name}</span>
                    <span class="opacity-70">
                      — {alert.percent}% de asistencia (bajo el {trunc(
                        AttendanceThresholds.low_attendance_threshold()
                      )}%)
                    </span>
                  </span>
                </li>
              </ul>
            </div>
          </div>
        </div>
      </div>

      <GroupSwitcher.sheet
        open={@group_switcher_open}
        rows={@switcher_rows}
        current_group_id={@group.id}
      />
    </Layouts.dashboard>
    """
  end
end
