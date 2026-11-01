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
  alias SgAdmin.Groups
  alias SgAdmin.Groups.NetworkAttendancePanel
  alias SgAdmin.Groups.Queries.GroupSubtree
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
       contacted: %{},
       page_title: "Panel"
     )
     |> assign_pending_tasks()
     |> assign_case_inbox()
     |> assign_my_activities()}
  end

  def handle_params(params, _uri, %{assigns: %{scope_groups: []}} = socket),
    do: {:noreply, assign(socket, view: parse_view(params["view"]))}

  def handle_params(params, _uri, socket) do
    panel =
      NetworkAttendancePanel.build(socket.assigns.scope_groups, socket.assigns.current_user,
        event_id: params["event_id"],
        period: params["range"],
        compliance_week: parse_date(params["week"])
      )

    {:noreply, assign(socket, panel: panel, view: parse_view(params["view"]))}
  end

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

  # WhatsApp / llamada desde una alerta de Hoy: el hook `.LogContact` avisa al
  # tocar y aquí queda registrada como Activity; «Deshacer» solo en esta sesión.
  def handle_event("log-contact", %{"profile" => profile_id, "kind" => kind} = params, socket)
      when kind in ~w(call message) do
    case FollowUp.log_activity(
           %{kind: String.to_existing_atom(kind), profile_id: profile_id, body: params["body"]},
           actor: socket.assigns.current_user
         ) do
      {:ok, activity} ->
        {:noreply,
         socket
         |> update(:contacted, &Map.put(&1, profile_id, activity.id))
         |> put_flash(:info, "Contacto registrado.")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo registrar el contacto.")}
    end
  end

  def handle_event("undo-contact", %{"profile" => profile_id}, socket) do
    actor = socket.assigns.current_user

    with activity_id when is_binary(activity_id) <- socket.assigns.contacted[profile_id],
         {:ok, activity} <- FollowUp.get_activity(activity_id, actor: actor),
         :ok <- FollowUp.destroy_activity(activity, actor: actor) do
      {:noreply,
       socket
       |> update(:contacted, &Map.delete(&1, profile_id))
       |> put_flash(:info, "Contacto deshecho.")}
    else
      _ -> {:noreply, put_flash(socket, :error, "No se pudo deshacer.")}
    end
  end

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

      <div :if={@view != :metrics} class="mb-4 flex flex-col gap-4">
        <HomeComponents.attendance_cta
          :if={@can_take_attendance?}
          path={@cta_path}
          done={@cta_done}
          groups={@group_statuses}
        />
        <HomeMetricsComponents.alerts_card
          panel={@panel}
          contacted={@contacted}
          leader_name={@current_profile.name}
        />
        <HomeComponents.case_inbox_card inbox={@case_inbox} />
        <HomeComponents.pending_tasks_card tasks={@pending_tasks} />
        <details id="my-activities-fold" class="group">
          <summary class="cursor-pointer select-none px-1 py-2 text-sm font-semibold text-base-content/70">
            Mi actividad reciente
          </summary>
          <HomeComponents.my_activities_card activities={@my_activities} me={@current_profile.id} />
        </details>
      </div>

      <div :if={@panel.events == []} class="card border border-base-300 bg-base-100 p-8 text-center">
        <p class="text-sm opacity-70">
          Ningún grupo de tu red reporta un evento con seguimiento de asistencia todavía.
        </p>
      </div>

      <details
        :if={@panel.selected_event}
        open={@leads_network? or @view == :metrics}
        class="flex flex-col gap-4.5"
      >
        <summary class="hidden cursor-pointer select-none list-none items-center gap-1.5 text-[13px] font-semibold text-base-content/70 lg:flex [&::-webkit-details-marker]:hidden">
          Ver métricas de la red <span class="text-xs">▾</span>
        </summary>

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
      </details>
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
