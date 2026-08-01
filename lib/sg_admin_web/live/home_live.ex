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

    {:ok,
     assign(socket,
       groups: groups,
       event_cards: event_cards,
       page_title: "Panel"
     )}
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
      attendance_path: attendance_path
    }
  end

  defp format_percent(nil), do: "—"
  defp format_percent(percent), do: "#{percent}%"

  defp unmarked_count(report), do: Enum.count(report.rows, &(&1.last_status in [:unmarked, nil]))

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title="Panel">
      <div :if={@event_cards != []} class="grid grid-cols-1 sm:grid-cols-2 lg:grid-cols-3 gap-4 mb-6">
        <div :for={card <- @event_cards} class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body p-4 gap-2">
            <p class="text-xs uppercase opacity-60">{card.group.name}</p>
            <h2 class="card-title text-base">{card.event.title || card.scope_name}</h2>

            <div class="flex items-center gap-4 py-2">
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

      <ul :if={@event_cards == [] and @groups != []} class="space-y-2">
        <li :for={group <- @groups}>
          <.link navigate={~p"/groups/#{group.id}/attendance"} class="link">
            {group.name}
          </.link>
        </li>
      </ul>

      <p :if={@groups == []} class="text-sm opacity-70">
        No lideras ningún grupo todavía. Contacta a un administrador.
      </p>
    </Layouts.dashboard>
    """
  end
end
