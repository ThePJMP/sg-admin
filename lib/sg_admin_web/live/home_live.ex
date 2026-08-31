defmodule SgAdminWeb.HomeLive do
  @moduledoc """
  Landing dashboard for a logged-in leader: one summary card per tracked
  `Event` relevant to every `Group` they lead — events their own roster
  contributes to (`GroupTrackedEvents`, with an "Tomar asistencia" link)
  plus events aggregating a supervised descendant group's roster
  (`SupervisedEvents`, view-only — the descendant's own leader is the one
  who takes its attendance). Each card links to that event's full
  `EventDashboardLive` panel. Attendance is the only card type today, but
  this page is meant to grow other leader-facing sections over time
  (avisos, follow-up actions, class progress, etc.) — each such section
  should be its own card block here, not a takeover of the page the way
  the old auto-redirect-to-attendance behavior was.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Accounts
  alias SgAdmin.Groups
  alias SgAdmin.Groups.EventAttendanceReport
  alias SgAdminWeb.Helpers.{EventScope, GroupTrackedEvents, SupervisedEvents}

  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user
    profile = socket.assigns.current_profile

    groups =
      Groups.list_groups_led_by!(
        actor: actor,
        query: [filter: [leaders: [id: profile.id]]]
      )

    event_cards =
      groups
      |> Enum.flat_map(&event_cards_for_group(&1, actor))
      |> Enum.uniq_by(& &1.event.id)

    admin_summary = if profile.admin && groups == [], do: admin_summary(actor)

    {:ok,
     assign(socket,
       groups: groups,
       event_cards: event_cards,
       admin_summary: admin_summary,
       page_title: "Panel"
     )}
  end

  defp admin_summary(actor) do
    %{
      organization_count: Groups.list_organizations!(actor: actor) |> length(),
      group_count: Groups.list_groups!(actor: actor) |> length(),
      user_count: Accounts.list_profiles!(actor: actor) |> Enum.count(& &1.user_id)
    }
  end

  defp event_cards_for_group(group, actor) do
    {contributed_events, shared_event_ids} = GroupTrackedEvents.resolve(group, actor)
    supervised_events = SupervisedEvents.resolve(group)

    contributed_cards =
      Enum.map(contributed_events, fn event ->
        build_card(event, group, actor,
          attendance_path: GroupTrackedEvents.attendance_path(event, group, shared_event_ids)
        )
      end)

    supervised_cards = Enum.map(supervised_events, &build_card(&1, group, actor, attendance_path: nil))

    contributed_cards ++ supervised_cards
  end

  defp build_card(event, group, actor, attendance_path: attendance_path) do
    event = Ash.load!(event, [:group, :organization], actor: actor, authorize?: false)
    report = EventAttendanceReport.by_member(event, actor)

    %{
      event: event,
      group: group,
      scope_name: EventScope.scope_name(event),
      report: report,
      weekly_percents: weekly_group_percents(report),
      attendance_path: attendance_path
    }
  end

  # Average attendance % per week across all members, oldest to newest.
  defp weekly_group_percents(report) do
    Enum.with_index(report.weeks)
    |> Enum.map(fn {_week, idx} ->
      statuses =
        report.rows
        |> Enum.map(&Enum.at(&1.statuses, idx))
        |> Enum.reject(&(&1 == :unmarked))

      case statuses do
        [] -> nil
        marked -> Float.round(Enum.count(marked, &(&1 == :present)) / length(marked) * 100, 1)
      end
    end)
  end

  defp sparkline_points(percents) do
    pairs = percents |> Enum.with_index() |> Enum.reject(fn {p, _} -> is_nil(p) end)

    case pairs do
      [] -> nil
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
      list when length(list) < 2 -> :neutral
      list ->
        avg = fn xs -> Enum.sum(xs) / length(xs) end
        {first, second} = Enum.split(list, half)
        if avg.(second) >= avg.(first), do: :up, else: :down
    end
  end

  defp format_percent(nil), do: "—"
  defp format_percent(percent), do: "#{percent}%"

  defp unmarked_count(report), do: Enum.count(report.rows, &(&1.last_status in [:unmarked, nil]))

  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      page_title="Panel"
      active={:panel}
    >
      <div :if={@groups != []} class="mb-6">
        <h2 class="text-sm font-semibold uppercase opacity-60 mb-2">Mis grupos</h2>
        <div class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-4">
          <.link
            :for={group <- @groups}
            navigate={~p"/groups/#{group.id}/dashboard"}
            class="card bg-base-100 shadow-sm border border-base-300 hover:border-primary/50 hover:shadow-md transition-all"
          >
            <div class="card-body p-4 gap-1">
              <p class="font-semibold">{group.name}</p>
              <p class="text-sm link">Ver panel</p>
            </div>
          </.link>
        </div>
      </div>

      <div :if={@event_cards != []} class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-4 mb-6">
        <div :for={card <- @event_cards} class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body p-4 gap-2">
            <p class="text-xs uppercase opacity-60">{card.group.name}</p>
            <h2 class="card-title text-base">{card.event.title || card.scope_name}</h2>

            <div class="flex items-center justify-between gap-4 py-2">
              <div class="flex items-center gap-4">
                <div>
                  <p class="text-xl font-bold">{format_percent(card.report.average_percent)}</p>
                  <p class="text-xs opacity-60">asistencia prom.</p>
                </div>
                <div :if={card.report.alerts != []}>
                  <p class="text-xl font-bold text-error">{length(card.report.alerts)}</p>
                  <p class="text-xs opacity-60">en alerta</p>
                </div>
                <div :if={unmarked_count(card.report) > 0}>
                  <p class="text-xl font-bold">{unmarked_count(card.report)}</p>
                  <p class="text-xs opacity-60">sin registrar</p>
                </div>
              </div>
              <svg
                :if={sparkline_points(card.weekly_percents)}
                viewBox="0 0 80 24"
                width="80"
                height="24"
                class="shrink-0 opacity-70"
              >
                <polyline
                  points={sparkline_points(card.weekly_percents)}
                  fill="none"
                  stroke="currentColor"
                  stroke-width="2"
                  class={if sparkline_trend(card.weekly_percents) == :up, do: "text-success", else: "text-error"}
                />
              </svg>
            </div>

            <div class="card-actions justify-end mt-2">
              <.link navigate={~p"/events/#{card.event.id}/dashboard"} class="link text-sm">
                Ver panel
              </.link>
              <.link :if={card.attendance_path} navigate={card.attendance_path} class="link text-sm">
                Tomar asistencia
              </.link>
            </div>
          </div>
        </div>
      </div>

      <div :if={@admin_summary} class="space-y-4">
        <p class="text-sm opacity-70">No lideras ningún grupo todavía, pero tienes acceso de administrador.</p>

        <div class="grid grid-cols-1 sm:grid-cols-3 gap-4">
          <.link navigate={~p"/admin/catalog"} class="card bg-base-100 shadow-sm border border-base-300 hover:border-primary/50 hover:shadow-md transition-all">
            <div class="card-body p-4 gap-1">
              <p class="text-xs uppercase opacity-60">Organizaciones</p>
              <p class="text-2xl font-bold">{@admin_summary.organization_count}</p>
              <p class="text-sm link">Ver catálogo</p>
            </div>
          </.link>
          <.link navigate={~p"/admin/catalog"} class="card bg-base-100 shadow-sm border border-base-300 hover:border-primary/50 hover:shadow-md transition-all">
            <div class="card-body p-4 gap-1">
              <p class="text-xs uppercase opacity-60">Grupos</p>
              <p class="text-2xl font-bold">{@admin_summary.group_count}</p>
              <p class="text-sm link">Ver catálogo</p>
            </div>
          </.link>
          <.link navigate={~p"/admin/users"} class="card bg-base-100 shadow-sm border border-base-300 hover:border-primary/50 hover:shadow-md transition-all">
            <div class="card-body p-4 gap-1">
              <p class="text-xs uppercase opacity-60">Usuarios</p>
              <p class="text-2xl font-bold">{@admin_summary.user_count}</p>
              <p class="text-sm link">Ver usuarios</p>
            </div>
          </.link>
        </div>
      </div>

      <p :if={@groups == [] and !@admin_summary} class="text-sm opacity-70">
        No lideras ningún grupo todavía. Contacta a un administrador.
      </p>
    </Layouts.dashboard>
    """
  end
end
