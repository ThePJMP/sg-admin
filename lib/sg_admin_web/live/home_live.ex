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
  is query-param plumbing (`?event_id`, `?range`, `?week`) and rendering.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Accounts
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.{AbsenceBoard, RecentContacts}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.NetworkAttendancePanel
  alias SgAdmin.Groups.Queries.GroupSubtree
  alias SgAdminWeb.Components.ContactPanel
  alias SgAdminWeb.HomeComponents
  alias SgAdminWeb.HomeMetricsComponents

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
       birthdays: birthdays(actor, scope_groups),
       contacted: %{},
       page_title: "Panel"
     )
     |> assign_team(leads_network?, scope_groups, actor)
     |> assign_pending_tasks()
     |> assign_case_inbox()
     |> assign_approvals()
     |> assign_my_activities()}
  end

  # The leader states run the alert engine once more, so they load off the
  # critical path; the card shows a skeleton meanwhile. Only on the connected
  # mount (the static render has no one to push the result to).
  defp assign_team(socket, true, scope_groups, actor) do
    if connected?(socket) do
      assign_async(socket, :team, fn ->
        {:ok,
         %{
           team:
             SgAdmin.FollowUp.LeaderHealth.for_scope(
               scope_groups,
               actor,
               SgAdmin.LocalDate.today()
             )
         }}
      end)
    else
      assign(socket, :team, Phoenix.LiveView.AsyncResult.loading())
    end
  end

  defp assign_team(socket, false, _scope_groups, _actor),
    do: assign(socket, :team, Phoenix.LiveView.AsyncResult.ok([]))

  defp birthdays(_actor, []), do: []

  defp birthdays(actor, _scope_groups),
    do: SgAdmin.FollowUp.NetworkActivity.birthdays(actor, SgAdmin.LocalDate.today(), 30)

  def handle_params(params, _uri, %{assigns: %{scope_groups: []}} = socket),
    do: {:noreply, assign(socket, view: parse_view(params["view"]))}

  def handle_params(params, _uri, socket) do
    panel =
      NetworkAttendancePanel.build(socket.assigns.scope_groups, socket.assigns.current_user,
        event_id: params["event_id"],
        period: params["range"],
        compliance_week: parse_date(params["week"])
      )
      |> without_cased_alerts(socket.assigns.current_user)

    {:noreply,
     socket
     |> assign(panel: panel, view: parse_view(params["view"]))
     |> assign_contacts()}
  end

  # The contact panel on each alert reports changes here; the contact line
  # («✓ Llamada · 1 nov · Deshacer») is rebuilt from the same recent-contacts
  # query Alertas uses.
  def handle_info({:contact_panel, _event} = message, socket),
    do: {:noreply, message |> ContactPanel.handle_message(socket) |> assign_contacts()}

  # Same classification as Alertas (AbsenceBoard): only «Contactar» people stay
  # in the KPI. The card also keeps «contacted» rows so the contact can be undone.
  defp without_cased_alerts(panel, actor) do
    rows = AbsenceBoard.from_engine(panel.alerts, actor).rows
    {pending, attended} = Enum.split_with(rows, &(&1.state == :needs_contact))

    panel
    |> put_in(
      [:alerts, :alerts],
      Enum.filter(rows, &(&1.state in [:needs_contact, :contacted] and Map.has_key?(&1, :level)))
    )
    |> put_in([:kpis, :people_in_alert], length(pending))
    |> put_in([:kpis, :people_attended], length(attended))
  end

  defp assign_contacts(
         %{assigns: %{panel: %{alerts: %{alerts: alerts, settings: settings}}}} = socket
       ) do
    profile_ids = Enum.map(alerts, & &1.profile.id)
    assign(socket, contacted: RecentContacts.by_profile(profile_ids, settings.window_weeks))
  end

  defp assign_contacts(socket), do: socket

  # The mobile bottom nav splits the panel into two tabs ("Hoy" / "Métricas");
  # `?view=metrics` selects the analytics half. Desktop ignores it and shows
  # the whole panel. See `design_handoff_asistencia` Fase 1.
  defp parse_view("metrics"), do: :metrics
  defp parse_view(_), do: :today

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

  def handle_event("pick-period", %{"range" => range}, socket) do
    {:noreply, push_patch(socket, to: panel_path(socket, range: range))}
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

  def handle_event("approve_membership", %{"id" => id}, socket),
    do: answer_membership(socket, id, &Groups.approve_membership!/2, "Miembro aprobado")

  def handle_event("reject_membership", %{"id" => id}, socket),
    do: answer_membership(socket, id, &Groups.reject_membership!/2, "Sugerencia rechazada")

  def handle_event("complete-task", %{"activity" => activity_id}, socket) do
    actor = socket.assigns.current_user

    with {:ok, activity} <- FollowUp.get_activity(activity_id, actor: actor),
         {:ok, _} <- FollowUp.complete_activity(activity, actor: actor) do
      {:noreply, socket |> put_flash(:info, "Tarea completada.") |> assign_pending_tasks()}
    else
      _ -> {:noreply, put_flash(socket, :error, "No se pudo completar la tarea.")}
    end
  end

  def handle_event("postpone-task", %{"activity" => activity_id}, socket) do
    actor = socket.assigns.current_user

    with {:ok, activity} <- FollowUp.get_activity(activity_id, actor: actor),
         {:ok, _} <- FollowUp.postpone_activity(activity, actor: actor) do
      {:noreply,
       socket |> put_flash(:info, "Tarea pospuesta una semana.") |> assign_pending_tasks()}
    else
      _ -> {:noreply, put_flash(socket, :error, "No se pudo posponer la tarea.")}
    end
  end

  defp task_overdue?(%{due_on: nil}), do: false
  defp task_overdue?(%{due_on: due}), do: Date.compare(due, SgAdmin.LocalDate.today()) == :lt

  defp panel_path(%{assigns: assigns}, overrides), do: panel_path(assigns, overrides)

  defp panel_path(%{panel: panel} = assigns, overrides) do
    params =
      %{
        "event_id" => panel.selected_event && panel.selected_event.id,
        "range" => panel.period,
        "week" => Date.to_iso8601(panel.compliance_week),
        "view" => (assigns[:view] == :metrics && "metrics") || nil
      }
      |> Map.merge(Map.new(overrides, fn {k, v} -> {to_string(k), v} end))
      |> Enum.reject(fn {_, v} -> v in [nil, "today"] end)

    ~p"/?#{params}"
  end

  # What waits for me in the cases of every route (`CaseInbox`), so Hoy doesn't
  # say "al día" while a board has unassigned or stale cases.
  defp assign_approvals(socket) do
    assign(socket,
      approvals:
        SgAdmin.Groups.PendingApprovals.for_actor(
          socket.assigns.current_user,
          SgAdmin.LocalDate.today()
        )
    )
  end

  # Only answers what is still on the actor's list (the policy re-checks anyway).
  defp answer_membership(socket, id, action, message) do
    case Enum.find(socket.assigns.approvals, &(&1.membership.id == id)) do
      nil ->
        {:noreply, assign_approvals(socket)}

      %{membership: membership} ->
        action.(membership, actor: socket.assigns.current_user)
        {:noreply, socket |> put_flash(:info, message) |> assign_approvals()}
    end
  end

  defp assign_case_inbox(socket) do
    inbox =
      SgAdmin.FollowUp.CaseInbox.for_actor(
        socket.assigns.current_user,
        socket.assigns.current_profile
      )

    assign(socket, case_inbox: inbox)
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
      FollowUp.list_activities!(
        authorize?: false,
        query: [
          filter: [
            kind: :task,
            status: :pending,
            or: [
              [assigned_to_id: profile_id],
              [assigned_to_id: [is_nil: true], created_by_id: profile_id]
            ]
          ]
        ],
        load: [:profile, :group, :event, :created_by]
      )
      # Date no se compara con < (es un mapa): pasa por días para ordenar por fecha.
      |> Enum.sort_by(&Date.to_gregorian_days(&1.due_on || ~D[9999-12-31]))

    assign(socket, pending_tasks: tasks)
  end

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
          query: [filter: [role: [in: SgAdmin.Groups.Roles.leader_roles()], active: true]]
        )
        |> length()
    }
  end

  def render(%{scope_groups: []} = assigns) do
    ~H"""
    <HomeComponents.no_groups_home
      admin_summary={@admin_summary}
      can_take_attendance?={@can_take_attendance?}
      approvals={@approvals}
      case_inbox={@case_inbox}
      current_profile={@current_profile}
      flash={@flash}
      my_activities={@my_activities}
      pending_tasks={@pending_tasks}
    />
    """
  end

  def render(assigns) do
    assigns =
      assigns
      |> assign(:cta_path, cta_path(assigns.panel))
      |> assign(:cta_done, cta_done(assigns.panel))
      |> assign(:group_statuses, group_statuses(assigns.panel))

    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title="Panel"
      crumb={@panel.selected_event && HomeMetricsComponents.week_label(@panel.compliance_week)}
      active={(@view == :metrics && :metrics) || :panel}
    >
      <:controls>
        <HomeComponents.controls
          panel={@panel}
          view={@view}
          cta_path={@cta_path}
          cta_done={@cta_done}
        />
      </:controls>

      <%!-- Mobile segment: the bottom nav lands on "Hoy"; this flips to "Métricas". --%>
      <div
        :if={@panel.selected_event}
        id="panel-view-segment"
        class="mb-4 flex gap-0.5 rounded-[7px] border border-base-300 bg-base-200 p-0.5 lg:hidden"
      >
        <.link
          :for={{key, label} <- [{"today", "Hoy"}, {"metrics", "Métricas"}]}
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

      <div :if={@view != :metrics} class="mx-auto mb-4 flex max-w-4xl flex-col gap-4">
        <div>
          <h2 class="text-2xl font-bold">¿Qué quieres hacer?</h2>
          <p class="text-sm text-base-content/70">
            <span class="first-letter:uppercase inline-block">{HomeMetricsComponents.week_label(
              @panel.compliance_week
            )}</span>
          </p>
        </div>
        <HomeComponents.attendance_cta
          :if={@can_take_attendance?}
          path={@cta_path}
          done={@cta_done}
          groups={@group_statuses}
        />
        <HomeComponents.shortcuts
          alerts={Enum.count(@panel.alerts.alerts, &(!Map.has_key?(@contacted, &1.profile.id)))}
          tasks={length(@pending_tasks)}
          overdue_tasks={Enum.count(@pending_tasks, &task_overdue?/1)}
          cases={@case_inbox |> Enum.map(& &1.total) |> Enum.sum()}
          metrics_path={panel_path(assigns, view: "metrics")}
        />
        <p :if={@birthdays != []} id="home-birthdays" class="text-sm">
          🎂 <span class="font-semibold">Próximos cumpleaños:</span>
          <.link
            :for={{{p, on}, i} <- Enum.with_index(Enum.take(@birthdays, 6))}
            navigate={~p"/profiles/#{p.id}"}
            class="link"
          >{if i > 0, do: ", "}{p.name} ({(on == SgAdmin.LocalDate.today() && "hoy") ||
            SgAdminWeb.Helpers.EsDate.short(on)})</.link>
          <span :if={length(@birthdays) > 6} class="opacity-70">y {length(@birthdays) - 6} más</span>
        </p>
        <HomeComponents.approvals_card approvals={@approvals} />
        <.async_result :let={team} assign={@team}>
          <:loading><SgAdminWeb.TeamComponents.team_loading /></:loading>
          <:failed><SgAdminWeb.TeamComponents.team_failed /></:failed>
          <SgAdminWeb.TeamComponents.team_card team={team} />
        </.async_result>
        <div id="alerts-panel" class="hidden">
          <HomeMetricsComponents.alerts_card
            panel={@panel}
            contacted={@contacted}
            actor={@current_user}
            current_profile={@current_profile}
          />
        </div>
        <div id="pending-tasks-panel" class="hidden">
          <HomeComponents.pending_tasks_card tasks={@pending_tasks} />
        </div>
        <HomeComponents.recent_activity activities={@my_activities} me={@current_profile.id} />
      </div>

      <.link
        :if={@view == :metrics}
        patch={panel_path(assigns, view: "today")}
        class="mb-4 inline-block text-sm font-semibold text-primary"
      >
        ← Volver al inicio
      </.link>

      <div :if={@panel.events == []} class="card border border-base-300 bg-base-100 p-8 text-center">
        <p class="text-sm opacity-70">
          Ningún grupo de tu red reporta un evento con seguimiento de asistencia todavía.
        </p>
      </div>

      <SgAdminWeb.AlertsComponents.silent_groups silent_groups={
        Map.get(@panel.alerts, :silent_groups, [])
      } />

      <div :if={@panel.selected_event && @view == :metrics} class="flex flex-col gap-4.5">
        <%!-- KPIs --%>
        <HomeMetricsComponents.kpis panel={@panel} view={@view} />

        <div class="flex flex-wrap items-start gap-4">
          <%!-- left column --%>
          <div class="flex min-w-0 flex-1 basis-[600px] flex-col gap-4">
            <HomeMetricsComponents.compliance panel={@panel} view={@view} />
            <HomeMetricsComponents.ranking panel={@panel} view={@view} />
          </div>

          <%!-- right column --%>
          <div class="flex min-w-[300px] flex-1 basis-[320px] flex-col gap-4">
            <HomeMetricsComponents.absence_reasons_card panel={@panel} view={@view} />
          </div>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end

  # The capture CTA only shows when there's a concrete group+event to
  # capture for — a network leader has no single group, so it targets the
  # first group in the compliance list.
  defp cta_path(%{selected_event: nil}), do: nil

  defp cta_path(%{selected_event: event, compliance: [%{group: group} | _]}) do
    ~p"/groups/#{group.id}/attendance?event_id=#{event.id}"
  end

  defp cta_path(_), do: nil

  # Per-group «Pendiente/Listo» for the mobile CTA. Only for a handful of groups
  # (a network leader with dozens keeps the single button), and «listo» only
  # when the meeting on record falls in the selected week (see `cta_done/1`).
  @max_status_groups 4

  defp group_statuses(%{selected_event: %{} = event, compliance: compliance} = panel)
       when length(compliance) in 2..@max_status_groups do
    date = panel[:compliance_meeting_date]
    week = panel.compliance_week

    in_week? =
      date && Date.compare(date, week) != :lt && Date.compare(date, Date.add(week, 6)) != :gt

    for entry <- compliance do
      %{
        name: entry.group.name,
        done?: entry.reported? && in_week? == true,
        path: ~p"/groups/#{entry.group.id}/attendance?event_id=#{event.id}"
      }
    end
  end

  defp group_statuses(_), do: []

  # «Done» only when the CTA's group has a record for the selected week itself:
  # `reported?` can come from an earlier meeting when the week had none.
  defp cta_done(%{compliance: [%{reported?: true} = entry | _]} = panel) do
    week = panel.compliance_week
    date = panel[:compliance_meeting_date]

    if date && Date.compare(date, week) != :lt && Date.compare(date, Date.add(week, 6)) != :gt,
      do: %{
        group: entry.group.name,
        present: entry.present,
        absent: entry.absent,
        justified: entry.justified,
        skipped?: entry.skipped?
      }
  end

  defp cta_done(_), do: nil
end
