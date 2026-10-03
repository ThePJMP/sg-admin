defmodule SgAdminWeb.HomeLive do
  @moduledoc """
  The leader's landing screen (`/`) — the **network panel** of
  `design_handoff_asistencia` §2 (PLAN.md Etapa 3). Everything on it is
  scoped to one event, chosen in the header `<select>`: KPIs, a weekly
  registration-compliance table, an attendance-by-group ranking, the
  person-level alert summary, and absence reasons.

  Scope is whatever `Group`s the actor leads (their network for a network
  leader, their group for a group leader) plus every descendant. Admins who
  lead nothing get a small catalog summary instead.

  `SgAdmin.Groups.NetworkAttendancePanel` does the aggregation; this module
  is query-param plumbing (`?event_id`, `?rango`, `?week`) and rendering.
  """
  use SgAdminWeb, :live_view
  require Ash.Query

  alias SgAdmin.Accounts
  alias SgAdmin.FollowUp
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{AttendanceThresholds, NetworkAttendancePanel}
  alias SgAdmin.Groups.Queries.GroupSubtree
  alias SgAdminWeb.Helpers.EsDate

  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user
    profile = socket.assigns.current_profile

    scope_groups =
      Groups.list_groups_led_by!(
        actor: actor,
        query: [filter: [leaders: [id: profile.id]]]
      )

    admin_summary = if profile.admin && scope_groups == [], do: admin_summary(actor)

    leads_network? =
      scope_groups != [] and length(GroupSubtree.groups(scope_groups)) > length(scope_groups)

    {:ok,
     socket
     |> assign(
       scope_groups: scope_groups,
       admin_summary: admin_summary,
       leads_network?: leads_network?,
       panel: nil,
       page_title: "Panel"
     )
     |> assign_pending_tasks()
     |> assign_my_activities()}
  end

  def handle_params(params, _uri, %{assigns: %{scope_groups: []}} = socket),
    do: {:noreply, assign(socket, view: parse_view(params["view"]))}

  def handle_params(params, _uri, socket) do
    panel =
      NetworkAttendancePanel.build(socket.assigns.scope_groups, socket.assigns.current_user,
        event_id: params["event_id"],
        period: params["rango"],
        compliance_week: parse_date(params["week"])
      )

    {:noreply, assign(socket, panel: panel, view: parse_view(params["view"]))}
  end

  # The mobile bottom nav splits the panel into two tabs ("Hoy" / "Métricas");
  # `?view=metricas` selects the analytics half. Desktop ignores it and shows
  # the whole panel. See `design_handoff_asistencia` Fase 1.
  defp parse_view("metricas"), do: :metricas
  defp parse_view(_), do: :hoy

  defp parse_date(nil), do: nil

  defp parse_date(string) do
    case Date.from_iso8601(string) do
      {:ok, date} -> date
      _ -> nil
    end
  end

  # --- navigation ----------------------------------------------------------

  def handle_event("pick-event", %{"event_id" => event_id}, socket) do
    {:noreply, push_patch(socket, to: panel_path(socket, event_id: event_id))}
  end

  def handle_event("pick-period", %{"rango" => rango}, socket) do
    {:noreply, push_patch(socket, to: panel_path(socket, rango: rango))}
  end

  def handle_event("shift-week", %{"by" => by}, socket) do
    current = socket.assigns.panel.compliance_week
    week = Date.add(current, String.to_integer(by) * 7)

    if Date.compare(week, Date.beginning_of_week(SgAdmin.LocalDate.today())) == :gt do
      {:noreply, socket}
    else
      {:noreply, push_patch(socket, to: panel_path(socket, week: Date.to_iso8601(week)))}
    end
  end

  def handle_event("complete-task", %{"activity" => activity_id}, socket) do
    actor = socket.assigns.current_user

    with {:ok, activity} <- Ash.get(SgAdmin.FollowUp.Activity, activity_id, actor: actor),
         {:ok, _} <- FollowUp.complete_activity(activity, actor: actor) do
      {:noreply, socket |> put_flash(:info, "Tarea completada.") |> assign_pending_tasks()}
    else
      _ -> {:noreply, put_flash(socket, :error, "No se pudo completar la tarea.")}
    end
  end

  def handle_event("postpone-task", %{"activity" => activity_id}, socket) do
    actor = socket.assigns.current_user

    with {:ok, activity} <- Ash.get(SgAdmin.FollowUp.Activity, activity_id, actor: actor),
         {:ok, _} <- FollowUp.postpone_activity(activity, actor: actor) do
      {:noreply,
       socket |> put_flash(:info, "Tarea pospuesta una semana.") |> assign_pending_tasks()}
    else
      _ -> {:noreply, put_flash(socket, :error, "No se pudo posponer la tarea.")}
    end
  end

  defp panel_path(%{assigns: assigns}, overrides), do: panel_path(assigns, overrides)

  defp panel_path(%{panel: panel} = assigns, overrides) do
    params =
      %{
        "event_id" => panel.selected_event && panel.selected_event.id,
        "rango" => panel.period,
        "week" => Date.to_iso8601(panel.compliance_week),
        "view" => (assigns[:view] == :metricas && "metricas") || nil
      }
      |> Map.merge(Map.new(overrides, fn {k, v} -> {to_string(k), v} end))
      |> Enum.reject(fn {_, v} -> v in [nil, "hoy"] end)

    ~p"/?#{params}"
  end

  # "Mis actividades" (Etapa 9c, participantes múltiples): contacts
  # I registered *or took part in* — a sub-leader sees the visit their leader
  # logged with them. Tasks stay in "Pendientes"; system rows (handoff,
  # stage_change) aren't contact.
  defp assign_my_activities(socket) do
    activities =
      SgAdmin.FollowUp.list_activities_involving!(socket.assigns.current_profile.id,
        authorize?: false,
        query: [
          filter: [kind: [in: [:note, :call, :visit, :message]]],
          sort: [inserted_at: :desc],
          limit: 8
        ],
        load: [:profile, :participants]
      )

    assign(socket, my_activities: activities)
  end

  # "Pendientes" (design_handoff_asistencia/ETAPA_8.md §4b, 8b): pending
  # tasks assigned to me, or created by me and left unassigned — a loose
  # task with no target belongs to its creator's own Hoy, per §7's "sí,
  # propuesta". Overdue first, then soonest due, undated tasks last.
  defp assign_pending_tasks(socket) do
    profile_id = socket.assigns.current_profile.id

    tasks =
      SgAdmin.FollowUp.Activity
      |> Ash.Query.filter(kind == :task and status == :pending)
      |> Ash.Query.filter(
        assigned_to_id == ^profile_id or
          (is_nil(assigned_to_id) and created_by_id == ^profile_id)
      )
      |> Ash.Query.load([:profile, :group, :event, :created_by])
      |> Ash.read!(authorize?: false)
      |> Enum.sort_by(&{&1.due_on == nil, &1.due_on || SgAdmin.LocalDate.today()})

    assign(socket, pending_tasks: tasks)
  end

  defp task_target_line(%{profile: %{name: name}}) when is_binary(name), do: name
  defp task_target_line(%{group: %{name: name}}) when is_binary(name), do: name
  defp task_target_line(%{event: %{title: title}}) when is_binary(title), do: title
  defp task_target_line(_), do: nil

  defp task_due_label(nil), do: nil

  defp task_due_label(due_on) do
    cond do
      Date.compare(due_on, SgAdmin.LocalDate.today()) == :lt -> "Venció #{EsDate.short(due_on)}"
      due_on == SgAdmin.LocalDate.today() -> "Vence hoy"
      true -> "Vence #{EsDate.short(due_on)}"
    end
  end

  defp task_overdue?(nil), do: false
  defp task_overdue?(due_on), do: Date.compare(due_on, SgAdmin.LocalDate.today()) == :lt

  # --- formatting --------------------------------------------------------

  defp admin_summary(actor) do
    %{
      organization_count: Groups.list_organizations!(actor: actor) |> length(),
      group_count: Groups.list_groups!(actor: actor) |> length(),
      user_count: Accounts.list_profiles!(actor: actor) |> Enum.count(& &1.user_id),
      group_type_count: Groups.list_group_types!(actor: actor) |> length(),
      event_count: Groups.list_events!(actor: actor) |> length(),
      leader_count:
        Groups.list_group_memberships!(
          actor: actor,
          query: [filter: [role: [in: [:leader, :sub_leader, :coordinator]], active: true]]
        )
        |> length()
    }
  end

  # "Primeros pasos" (ETAPA_9.md §5g/9e): the admin's setup checklist, in the
  # order the work has to happen (groups need types, leaders need groups).
  defp setup_steps(summary) do
    [
      {"Crear tipos de grupo", "Red, Zona, Grupo pequeño… lo que use tu iglesia.",
       summary.group_type_count > 0, ~p"/admin/group-types"},
      {"Crear grupos", "La estructura real: quién cuelga de quién.", summary.group_count > 0,
       ~p"/admin/groups"},
      {"Crear un evento", "La reunión cuya asistencia quieres seguir.", summary.event_count > 0,
       ~p"/admin/events"},
      {"Asignar líderes", "Cada líder carga su propia lista y toma asistencia.",
       summary.leader_count > 0, ~p"/admin/groups"}
    ]
  end

  defp format_percent(nil), do: "—"
  defp format_percent(percent), do: "#{percent}%"

  defp delta_line(nil, _period), do: "sin datos previos"

  defp delta_line(delta, period) do
    cond do
      delta > 0 -> "+#{round(delta)} pts vs. #{period_label(period)} previas"
      delta < 0 -> "−#{abs(round(delta))} pts vs. #{period_label(period)} previas"
      true -> "igual que las #{period_label(period)} previas"
    end
  end

  defp alert_breakdown(%{alerts: alerts, no_data: no_data}) do
    {
      Enum.count(alerts, &(&1.level == :disconnecting)),
      Enum.count(alerts, &(&1.level == :dropped_event)),
      length(no_data)
    }
  end

  defp event_option_label(%{label: label, group_count: 0}), do: label
  defp event_option_label(%{label: label, group_count: 1}), do: "#{label} · 1 grupo"
  defp event_option_label(%{label: label, group_count: n}), do: "#{label} · #{n} grupos"

  @period_labels %{"6w" => "6 semanas", "3m" => "3 meses", "12m" => "12 meses"}
  defp period_label(key), do: Map.fetch!(@period_labels, key)

  defp week_label(date), do: EsDate.week_of(date)

  # `Meeting.week_date` is always the Monday that starts its ISO week, even
  # for an event that actually meets on another weekday (e.g. a Sunday
  # "Celebración") — shift it to the event's real weekday before showing it,
  # so the panel says "20 sep" instead of the Monday "14 sep".
  defp week_display_date(week_date, %{weekday: weekday}) when is_integer(weekday) do
    Date.add(week_date, weekday - 1)
  end

  defp week_display_date(week_date, _event), do: week_date

  # The compliance table shows whatever meeting `week_report` resolved to;
  # when that isn't the selected week (no meeting that week), say so.
  defp stale_week_note(nil, _selected, _event), do: "Este evento no tiene reuniones registradas."

  defp stale_week_note(meeting_date, selected, event) do
    if Date.beginning_of_week(meeting_date) == Date.beginning_of_week(selected) do
      nil
    else
      "No hubo reunión esa semana — se muestra la del #{EsDate.short(week_display_date(meeting_date, event))}."
    end
  end

  # {text, classes} — the design uses a chip, not a hue: neutral ink for
  # "bien", accent tint for "regular", solid accent for "bajo".
  defp health_chip(nil), do: {"Sin datos", "bg-base-300 text-base-content/70"}

  defp health_chip(percent) do
    case AttendanceThresholds.status(percent) do
      :pending -> {"Sin datos", "bg-base-300 text-base-content/70"}
      :good -> {"#{percent}% · Bien", "bg-[#eae7e7] text-base-content/80"}
      :regular -> {"#{percent}% · Regular", "bg-[#fff2ef] text-[#7c1405]"}
      :low -> {"#{percent}% · Bajo", "bg-primary text-primary-content"}
    end
  end

  defp bar_class(nil), do: "bg-base-300"

  defp bar_class(percent) do
    if AttendanceThresholds.low_attendance?(percent), do: "bg-primary", else: "bg-secondary"
  end

  defp alert_tone(:disconnecting), do: "bg-primary text-primary-content"
  defp alert_tone(:dropped_event), do: "bg-[#fff2ef] text-[#7c1405]"
  defp alert_tone(_), do: "bg-base-300 text-base-content/70"

  defp alert_weeks_label(%{events: []}), do: "—"

  defp alert_weeks_label(%{events: events}) do
    weeks = events |> Enum.map(& &1.weeks) |> Enum.max()
    "#{weeks} sem"
  end

  defp alert_context_line(%{level: :disconnecting}), do: "Sin aparecer en ninguno de sus eventos"

  defp alert_context_line(%{level: :dropped_event, events: events}) do
    "Dejó " <> (events |> Enum.map(&event_title(&1.event)) |> Enum.join(" y "))
  end

  defp alert_context_line(_), do: "—"

  # --- render ----------------------------------------------------------

  def render(%{scope_groups: []} = assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title="Panel"
      active={:panel}
    >
      <div class="flex flex-col gap-4">
        <.pending_tasks_card tasks={@pending_tasks} />
        <.my_activities_card activities={@my_activities} me={@current_profile.id} />
      </div>

      <div
        :if={@admin_summary && @admin_summary.group_count == 0}
        id="first-steps"
        class="rounded-lg border border-base-300 bg-base-100"
      >
        <div class="border-b border-base-200 px-4 py-3">
          <div class="text-sm font-semibold">Primeros pasos</div>
          <p class="text-xs text-base-content/70">
            Tu iglesia todavía no tiene grupos. Sigue estos pasos para empezar.
          </p>
        </div>
        <.link
          :for={{title, hint, done?, href} <- setup_steps(@admin_summary)}
          navigate={href}
          class="flex items-center gap-3 border-b border-base-200 px-4 py-3 last:border-b-0 hover:bg-base-200/50"
        >
          <span class={[
            "flex size-5 flex-none items-center justify-center rounded-full border text-[11px] font-bold",
            (done? && "border-secondary bg-secondary text-secondary-content") ||
              "border-base-content/30"
          ]}>
            {if done?, do: "✓"}
          </span>
          <span class="min-w-0">
            <span class={["block text-[13px] font-semibold", done? && "line-through opacity-70"]}>
              {title}
            </span>
            <span class="block text-xs text-base-content/70">{hint}</span>
          </span>
        </.link>
      </div>

      <div :if={@admin_summary && @admin_summary.group_count > 0} class="flex flex-col gap-4">
        <p class="text-sm opacity-70">
          No lideras ningún grupo todavía, pero tienes acceso de administrador.
        </p>
        <div class="grid grid-cols-1 gap-4 sm:grid-cols-3">
          <.link
            navigate={~p"/admin"}
            class="card border border-base-300 bg-base-100 p-4 shadow-sm transition-all hover:border-primary/50"
          >
            <p class="text-xs uppercase opacity-70">Organizaciones</p>
            <p class="text-2xl font-bold">{@admin_summary.organization_count}</p>
            <p class="text-sm link">Ver panel</p>
          </.link>
          <.link
            navigate={~p"/admin/groups"}
            class="card border border-base-300 bg-base-100 p-4 shadow-sm transition-all hover:border-primary/50"
          >
            <p class="text-xs uppercase opacity-70">Grupos</p>
            <p class="text-2xl font-bold">{@admin_summary.group_count}</p>
            <p class="text-sm link">Ver grupos</p>
          </.link>
          <.link
            navigate={~p"/admin/users"}
            class="card border border-base-300 bg-base-100 p-4 shadow-sm transition-all hover:border-primary/50"
          >
            <p class="text-xs uppercase opacity-70">Usuarios</p>
            <p class="text-2xl font-bold">{@admin_summary.user_count}</p>
            <p class="text-sm link">Ver usuarios</p>
          </.link>
        </div>
      </div>

      <p :if={!@admin_summary} class="text-sm opacity-70">
        No lideras ningún grupo todavía. Contacta a un administrador.
      </p>
    </Layouts.dashboard>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, :cta_path, cta_path(assigns.panel))

    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title="Panel"
      crumb={@panel.selected_event && week_label(@panel.compliance_week)}
      active={(@view == :metricas && :metricas) || :panel}
    >
      <:controls>
        <div :if={@panel.events != []} class="flex flex-1 items-center gap-2 lg:flex-none">
          <span class="text-[11px] font-semibold text-base-content/70">Evento</span>
          <form id="panel-event-form" class="min-w-0 flex-1 lg:flex-none" phx-change="pick-event">
            <select
              aria-label="Evento"
              name="event_id"
              class="h-8 w-full rounded-[7px] border border-[#bab6b6] bg-base-100 px-2 text-[13px] font-semibold lg:w-auto"
            >
              <option
                :for={opt <- @panel.events}
                value={opt.event.id}
                selected={@panel.selected_event && opt.event.id == @panel.selected_event.id}
              >
                {event_option_label(opt)}
              </option>
            </select>
          </form>
        </div>

        <div
          :if={@panel.selected_event}
          class={["flex items-center gap-2", @view != :metricas && "max-lg:hidden"]}
        >
          <span class="text-[11px] font-semibold text-base-content/70">Periodo</span>
          <div class="flex gap-0.5 rounded-[7px] border border-base-300 bg-base-200 p-0.5">
            <button
              :for={key <- ~w(6w 3m 12m)}
              type="button"
              phx-click="pick-period"
              phx-value-rango={key}
              class={[
                "rounded-[5px] px-2.5 py-1 text-xs font-medium transition-colors",
                @panel.period == key && "bg-base-100 font-semibold shadow-sm",
                @panel.period != key && "text-base-content/70"
              ]}
            >
              {period_label(key)}
            </button>
          </div>
        </div>

        <%!-- redundant with the "Asistencia" bottom-nav tab on mobile --%>
        <.link
          :if={@cta_path}
          navigate={@cta_path}
          class="btn btn-sm btn-primary hidden whitespace-nowrap rounded-[7px] lg:inline-flex"
        >
          Tomar asistencia
        </.link>
      </:controls>

      <div :if={@view != :metricas} class="mb-4 flex flex-col gap-4">
        <.pending_tasks_card tasks={@pending_tasks} />
        <.my_activities_card activities={@my_activities} me={@current_profile.id} />
      </div>

      <div :if={@panel.events == []} class="card border border-base-300 bg-base-100 p-8 text-center">
        <p class="text-sm opacity-70">
          Ningún grupo de tu red reporta un evento con seguimiento de asistencia todavía.
        </p>
      </div>

      <%!-- Mobile segment: the bottom nav lands on "Hoy"; this flips to "Métricas". --%>
      <div
        :if={@panel.selected_event}
        id="panel-view-segment"
        class="mb-4 flex gap-0.5 rounded-[7px] border border-base-300 bg-base-200 p-0.5 lg:hidden"
      >
        <.link
          :for={{key, label} <- [{"hoy", "Hoy"}, {"metricas", "Métricas"}]}
          patch={panel_path(assigns, view: key)}
          aria-current={(to_string(@view) == key && "page") || nil}
          class={[
            "flex-1 rounded-[5px] px-2.5 py-1.5 text-center text-[13px] transition-colors",
            (to_string(@view) == key && "bg-base-100 font-semibold shadow-sm") ||
              "font-medium text-base-content/70"
          ]}
        >
          {label}
        </.link>
      </div>

      <details
        :if={@panel.selected_event}
        open={@leads_network? or @view == :metricas}
        class="flex flex-col gap-4.5"
      >
        <summary class="hidden cursor-pointer select-none list-none items-center gap-1.5 text-[13px] font-semibold text-base-content/70 lg:flex [&::-webkit-details-marker]:hidden">
          Ver métricas de la red <span class="text-xs">▾</span>
        </summary>

        <%!-- KPIs --%>
        <% {disc, dropped, _no_data} = alert_breakdown(@panel.alerts) %>
        <% {reported, total_groups} = @panel.kpis.groups_reported %>
        <div
          class={[
            "grid gap-3",
            @view != :metricas && "max-lg:hidden"
          ]}
          style="grid-template-columns:repeat(auto-fit,minmax(150px,1fr))"
        >
          <div class="rounded-lg border border-base-300 bg-base-100 px-3.5 pb-3.5 pt-3.5">
            <div class="min-h-[26px] text-[11px] leading-tight text-base-content/70">
              Asistencia a {event_title(@panel.selected_event)} · {period_label(@panel.period)}
            </div>
            <div class="text-[27px] font-bold leading-none -tracking-[0.02em]">
              {format_percent(@panel.kpis.event_attendance)}
            </div>
            <div class="mt-1 text-[11px] text-base-content/70">
              {delta_line(@panel.kpis.event_attendance_delta, @panel.period)}
            </div>
          </div>

          <div class="rounded-lg border border-base-300 bg-base-100 px-3.5 pb-3.5 pt-3.5">
            <div class="min-h-[26px] text-[11px] leading-tight text-base-content/70">
              Grupos que reportaron
            </div>
            <div class="text-[27px] font-bold leading-none -tracking-[0.02em] text-[#ae1800]">
              {reported}<span class="text-base-content/70">/{total_groups}</span>
            </div>
            <div class="mt-1 text-[11px] text-base-content/70">
              {week_label(@panel.compliance_week)}
            </div>
          </div>

          <div class="rounded-lg border border-base-300 bg-base-100 px-3.5 pb-3.5 pt-3.5">
            <div class="min-h-[26px] text-[11px] leading-tight text-base-content/70">
              Personas en alerta
            </div>
            <div class="text-[27px] font-bold leading-none -tracking-[0.02em] text-[#ae1800]">
              {@panel.kpis.people_in_alert}
            </div>
            <div class="mt-1 text-[11px] text-base-content/70">
              {disc} se {(disc == 1 && "desconecta") || "desconectan"} · {dropped} {(dropped == 1 &&
                                                                                       "dejó") ||
                "dejaron"} un evento
            </div>
          </div>
        </div>

        <div class="flex flex-wrap items-start gap-4">
          <%!-- left column --%>
          <div class="flex min-w-0 flex-1 basis-[600px] flex-col gap-4">
            <%!-- compliance --%>
            <div class={[
              "rounded-lg border border-base-300 bg-base-100",
              @view != :hoy && "max-lg:hidden"
            ]}>
              <div class="flex flex-wrap items-center justify-between gap-3 border-b border-base-200 px-4 py-3">
                <div>
                  <div class="text-sm font-semibold">
                    Cumplimiento de registro · {event_title(@panel.selected_event)}
                  </div>
                  <div class="mt-px text-xs text-base-content/70">
                    {elem(@panel.kpis.groups_reported, 0)} de {elem(@panel.kpis.groups_reported, 1)} grupos que reportan este evento ya marcaron · semanal, no depende del periodo
                  </div>
                </div>
                <div class="flex items-center overflow-hidden rounded-[7px] border border-base-300">
                  <button
                    type="button"
                    phx-click="shift-week"
                    phx-value-by="-1"
                    class="h-[30px] w-[30px] border-r border-base-200 text-[13px] text-base-content/70 hover:bg-base-200"
                  >
                    ‹
                  </button>
                  <div class="whitespace-nowrap px-3 text-xs font-semibold">
                    {EsDate.short(week_display_date(@panel.compliance_week, @panel.selected_event))}
                  </div>
                  <button
                    type="button"
                    phx-click="shift-week"
                    phx-value-by="1"
                    class="h-[30px] w-[30px] border-l border-base-200 text-[13px] text-base-content/70 hover:bg-base-200 disabled:opacity-30"
                    disabled={
                      Date.compare(
                        @panel.compliance_week,
                        Date.beginning_of_week(SgAdmin.LocalDate.today())
                      ) !=
                        :lt
                    }
                  >
                    ›
                  </button>
                </div>
              </div>

              <% stale =
                stale_week_note(
                  @panel.compliance_meeting_date,
                  @panel.compliance_week,
                  @panel.selected_event
                ) %>
              <div
                :if={stale}
                class="border-b border-base-200 bg-[#fff2ef] px-4 py-2 text-xs text-[#7c1405]"
              >
                {stale}
              </div>

              <%!-- Mobile: tappable group rows (design_handoff Fase 1 "Hoy" for a network leader). --%>
              <div class="flex flex-col lg:hidden">
                <.link
                  :for={row <- @panel.compliance}
                  navigate={
                    ~p"/groups/#{row.group.id}/attendance?event_id=#{@panel.selected_event.id}"
                  }
                  class="flex items-center gap-3 border-b border-base-200 px-4 py-3 last:border-0"
                >
                  <div class="min-w-0 flex-1">
                    <div class="truncate text-[15px] font-semibold">{row.group.name}</div>
                    <div class="truncate text-xs text-base-content/70">
                      {row.leader_name || "—"}{row.type_name && " · #{row.type_name}"}
                    </div>
                  </div>
                  <div class="flex-none text-right">
                    <span class={[
                      "rounded-full px-2 py-0.5 text-[11px] font-semibold",
                      (row.reported? && "bg-[#eae7e7] text-base-content/70") ||
                        (row.unmarked > 0 && row.present + row.absent + row.justified > 0 &&
                           "bg-[#fff2ef] text-[#7c1405]") || "bg-primary text-primary-content"
                    ]}>
                      {(row.reported? && "#{row.present + row.absent + row.justified} marcados") ||
                        (row.present + row.absent + row.justified > 0 && "Incompleto") || "Sin marcar"}
                    </span>
                    <div class="mt-0.5 text-xs tabular-nums text-base-content/70">
                      {format_percent(row.average_percent)} promedio
                    </div>
                  </div>
                </.link>
                <p
                  :if={@panel.compliance == []}
                  class="px-4 py-6 text-center text-sm text-base-content/70"
                >
                  Ningún grupo reporta este evento.
                </p>
              </div>

              <div class="hidden overflow-x-auto lg:block">
                <table class="w-full min-w-[600px] text-[13px]">
                  <thead>
                    <tr class="text-[11px] font-semibold text-base-content/70 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-2.5 [&>th]:py-2.5 [&>th:first-child]:pl-4">
                      <th class="text-left">Grupo</th>
                      <th class="text-left">Líder</th>
                      <th class="text-left">Tipo</th>
                      <th class="text-left">Promedio</th>
                      <th class="text-right">Pres.</th>
                      <th class="text-right">Aus.</th>
                      <th class="text-right">Just.</th>
                      <th class="text-right">Sin marcar</th>
                      <th></th>
                    </tr>
                  </thead>
                  <tbody>
                    <tr
                      :for={row <- @panel.compliance}
                      class="[&>td]:border-b [&>td]:border-base-200 [&>td]:px-2.5 [&>td]:py-2.5 [&>td:first-child]:pl-4"
                    >
                      <td class="font-semibold">{row.group.name}</td>
                      <td class="text-base-content/70">{row.leader_name || "—"}</td>
                      <td class="text-base-content/70">{row.type_name || "—"}</td>
                      <td>
                        <% {label, chip} = health_chip(row.average_percent) %>
                        <span class={["rounded-full px-2 py-0.5 text-xs font-semibold", chip]}>
                          {label}
                        </span>
                      </td>
                      <td class="text-right tabular-nums">{row.present}</td>
                      <td class="text-right tabular-nums">{row.absent}</td>
                      <td class="text-right tabular-nums">{row.justified}</td>
                      <td class={[
                        "text-right tabular-nums",
                        (row.unmarked > 0 && "font-semibold text-[#ae1800]") || "text-base-content/70"
                      ]}>
                        {(row.unmarked == 0 && "—") || row.unmarked}
                      </td>
                      <td class="whitespace-nowrap py-2 pr-3 text-right">
                        <.link
                          navigate={
                            ~p"/groups/#{row.group.id}/attendance?event_id=#{@panel.selected_event.id}"
                          }
                          class={[
                            "rounded-[7px] border px-2.5 py-1 text-xs font-semibold",
                            row.reported? && "border-base-300 bg-base-100 text-base-content/70",
                            !row.reported? && "border-primary bg-[#fff2ef] text-[#7c1405]"
                          ]}
                        >
                          {if row.reported?, do: "Ver", else: "Marcar"}
                        </.link>
                      </td>
                    </tr>
                    <tr :if={@panel.compliance == []}>
                      <td colspan="9" class="px-4 py-6 text-center text-sm text-base-content/70">
                        Ningún grupo reporta este evento.
                      </td>
                    </tr>
                  </tbody>
                </table>
              </div>
            </div>

            <%!-- ranking --%>
            <div
              :if={@panel.ranking != []}
              class={[
                "rounded-lg border border-base-300 bg-base-100 px-4 pb-4.5 pt-3.5",
                @view != :metricas && "max-lg:hidden"
              ]}
            >
              <div class="mb-3.5 text-sm font-semibold">
                Asistencia a {event_title(@panel.selected_event)} · {period_label(@panel.period)}
              </div>
              <div class="flex flex-col gap-2.5">
                <div :for={row <- @panel.ranking} class="flex items-center gap-3.5">
                  <div class="min-w-[88px] flex-[0_1_170px] truncate text-[13px] text-base-content/80">
                    {row.name}
                  </div>
                  <div class="h-2 min-w-[150px] flex-1 overflow-hidden rounded-full bg-[#eae7e7]">
                    <div
                      class={["h-full rounded-full", bar_class(row.percent)]}
                      style={"width:#{row.percent || 0}%"}
                    >
                    </div>
                  </div>
                  <div class="w-10 flex-none text-right text-[13px] font-semibold tabular-nums">
                    {format_percent(row.percent)}
                  </div>
                </div>
              </div>
            </div>
          </div>

          <%!-- right column --%>
          <div class="flex min-w-[300px] flex-1 basis-[320px] flex-col gap-4">
            <%!-- people in alert --%>
            <div class="rounded-lg border border-base-300 bg-base-100 px-4 pb-4 pt-3.5">
              <div class="flex flex-wrap items-baseline justify-between gap-2.5">
                <div class="text-sm font-semibold">Personas en alerta</div>
              </div>
              <div class="mb-3 mt-0.5 text-xs leading-snug text-base-content/70">
                {alert_summary_line(@panel.alerts)}
              </div>
              <div class="flex flex-col gap-1.5">
                <button
                  :for={alert <- Enum.take(@panel.alerts.alerts, 4)}
                  type="button"
                  phx-click={JS.navigate(~p"/profiles/#{alert.profile.id}")}
                  class="flex items-center justify-between gap-2.5 rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-2 text-left hover:border-base-content/25 hover:bg-base-200"
                >
                  <span class="min-w-0">
                    <span class="block text-[13px] font-semibold">{alert.profile.name}</span>
                    <span class="block truncate text-xs text-base-content/70">
                      {alert_context_line(alert)}
                    </span>
                  </span>
                  <span class={[
                    "flex-none rounded-full px-2 py-0.5 text-[10px] font-semibold",
                    alert_tone(alert.level)
                  ]}>
                    {alert_weeks_label(alert)}
                  </span>
                </button>
                <p
                  :if={@panel.alerts.alerts == []}
                  class="py-3 text-center text-xs text-base-content/70"
                >
                  Nadie en alerta con el umbral actual.
                </p>
              </div>
            </div>

            <%!-- absence reasons --%>
            <div class={[
              "rounded-lg border border-base-300 bg-base-100 px-4 pb-4 pt-3.5",
              @view != :metricas && "max-lg:hidden"
            ]}>
              <div class="mb-3 text-sm font-semibold">
                Razones de ausencia · {period_label(@panel.period)}
              </div>
              <% reasons = Enum.sort_by(@panel.absence_reasons, fn {_, c} -> -c end) %>
              <% with_reason = reasons |> Enum.map(&elem(&1, 1)) |> Enum.sum() %>
              <% max_count = reasons |> Enum.map(&elem(&1, 1)) |> Enum.max(fn -> 1 end) %>
              <% total_absences = with_reason + @panel.absences_without_reason %>
              <div class="flex flex-col gap-2">
                <div :for={{reason, count} <- reasons} class="flex items-center gap-2.5 text-[13px]">
                  <div class="w-[118px] flex-none text-base-content/80">{reason}</div>
                  <div class="h-2 flex-1 overflow-hidden rounded-full bg-[#eae7e7]">
                    <div
                      class="h-full rounded-full bg-secondary"
                      style={"width:#{round(count / max_count * 100)}%"}
                    >
                    </div>
                  </div>
                  <div class="w-5 flex-none text-right font-semibold tabular-nums">{count}</div>
                </div>
                <p :if={reasons == []} class="text-xs text-base-content/70">
                  Ninguna ausencia con motivo registrado en el periodo.
                </p>
              </div>
              <div
                :if={total_absences > 0}
                class="mt-3 border-t border-base-200 pt-2.5 text-xs leading-normal text-base-content/70"
              >
                {with_reason} de {total_absences} ausencias tienen motivo. Las que no, son las que hay que llamar.
              </div>
            </div>
          </div>
        </div>
      </details>
    </Layouts.dashboard>
    """
  end

  defp event_title(nil), do: "el evento"
  defp event_title(%{title: title}) when is_binary(title) and title != "", do: title
  defp event_title(%{group: %{name: name}}) when is_binary(name), do: name
  defp event_title(%{organization: %{name: name}}) when is_binary(name), do: name
  defp event_title(_), do: "el evento"

  defp alert_summary_line(%{alerts: [], no_data: []}),
    do: "Nadie en alerta y todos los registros al día."

  defp alert_summary_line(%{} = data) do
    {disc, dropped, no_data_count} = alert_breakdown(data)

    "#{disc} se #{(disc == 1 && "está") || "están"} desconectando de todos sus eventos, " <>
      "#{dropped} solo #{(dropped == 1 && "dejó") || "dejaron"} uno. #{no_data_count} sin datos."
  end

  # The capture CTA only shows when there's a concrete group+event to
  # capture for — a network leader has no single group, so it targets the
  # first group in the compliance list.
  defp cta_path(%{selected_event: nil}), do: nil

  defp cta_path(%{selected_event: event, compliance: [%{group: group} | _]}) do
    ~p"/groups/#{group.id}/attendance?event_id=#{event.id}"
  end

  defp cta_path(_), do: nil

  # "Pendientes" (design_handoff_asistencia/ETAPA_8.md §4b): my own pending
  # tasks, shared between both render clauses (an admin with no groups still
  # sees theirs).
  defp pending_tasks_card(assigns) do
    ~H"""
    <div class="rounded-lg border border-base-300 bg-base-100">
      <div class="border-b border-base-200 px-4 py-3">
        <div class="text-sm font-semibold">Pendientes · {length(@tasks)}</div>
      </div>
      <p :if={@tasks == []} class="px-4 py-6 text-center text-sm text-base-content/70">
        Sin pendientes. Estás al día.
      </p>
      <div
        :for={task <- @tasks}
        class="flex flex-wrap items-start justify-between gap-x-3 gap-y-2 border-b border-base-200 px-4 py-3 last:border-b-0"
      >
        <div class="min-w-0 flex-1 basis-60">
          <div class="flex flex-wrap items-center gap-2">
            <span class="text-[13px] font-semibold">{task.body}</span>
            <span
              :if={task_due_label(task.due_on)}
              class={[
                "rounded-full px-2 py-0.5 text-[10px] font-semibold",
                (task_overdue?(task.due_on) && "bg-primary text-primary-content") ||
                  "bg-base-200 text-base-content/70"
              ]}
            >
              {task_due_label(task.due_on)}
            </span>
          </div>
          <p :if={task_target_line(task)} class="mt-0.5 text-xs text-base-content/70">
            {task_target_line(task)}
          </p>
        </div>
        <div class="flex flex-none gap-1.5">
          <button
            type="button"
            phx-click="complete-task"
            phx-value-activity={task.id}
            class="whitespace-nowrap rounded-[7px] border border-primary bg-primary px-2.5 py-1.5 text-xs font-semibold text-primary-content hover:bg-primary/90"
          >
            Completar
          </button>
          <button
            type="button"
            phx-click="postpone-task"
            phx-value-activity={task.id}
            class="whitespace-nowrap rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-1.5 text-xs font-semibold hover:bg-base-200"
          >
            Posponer
          </button>
        </div>
      </div>
    </div>
    """
  end

  defp activity_kind_label(:call), do: "Llamada"
  defp activity_kind_label(:visit), do: "Visita"
  defp activity_kind_label(:message), do: "Mensaje"
  defp activity_kind_label(_), do: "Nota"

  # "Con Luis" — the other participants, not me; nil when I was alone.
  defp with_line(activity, me) do
    case activity.participants |> Enum.reject(&(&1.id == me)) |> Enum.map(& &1.name) do
      [] -> nil
      names -> "con " <> Enum.join(Enum.sort(names), ", ")
    end
  end

  # "Mis actividades": recent contacts I registered or took part in.
  defp my_activities_card(assigns) do
    ~H"""
    <div id="my-activities" class="rounded-lg border border-base-300 bg-base-100">
      <div class="border-b border-base-200 px-4 py-3">
        <div class="text-sm font-semibold">Mis actividades</div>
      </div>
      <p :if={@activities == []} class="px-4 py-6 text-center text-sm text-base-content/70">
        Todavía no hay actividades tuyas.
      </p>
      <div
        :for={activity <- @activities}
        id={"my-activity-#{activity.id}"}
        class="border-b border-base-200 px-4 py-3 last:border-b-0"
      >
        <div class="flex flex-wrap items-baseline gap-x-2 text-[13px]">
          <span class="font-semibold">{activity_kind_label(activity.kind)}</span>
          <.link
            :if={activity.profile}
            navigate={~p"/profiles/#{activity.profile.id}"}
            class="hover:text-primary"
          >
            {activity.profile.name}
          </.link>
          <span :if={with_line(activity, @me)} class="text-base-content/70">
            · {with_line(activity, @me)}
          </span>
          <span class="text-xs text-base-content/70">
            · {SgAdminWeb.Helpers.EsDate.short(SgAdmin.LocalDate.from_utc(activity.inserted_at))}
          </span>
        </div>
        <p :if={activity.body} class="mt-0.5 truncate text-xs text-base-content/70">
          {activity.body}
        </p>
      </div>
    </div>
    """
  end
end
