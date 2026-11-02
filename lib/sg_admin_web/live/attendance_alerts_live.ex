defmodule SgAdminWeb.AttendanceAlertsLive do
  @moduledoc """
  The Alertas screen (`design_handoff_asistencia` §3, PLAN.md Etapa 6):
  identifies *who a leader should contact and why*, from the streak-based
  engine in `SgAdmin.Groups.AttendanceAlerts` — three separate signals
  (`:disconnecting` / `:dropped_event` / `:no_data`), each with its own
  suggested action.

  La regla (umbral, ventana, conmutadores) se configura desde
  `/admin/alerts` (`SgAdminWeb.AdminAlertsConfigLive`); esta pantalla solo
  la muestra en texto. Un líder de red con `notify_network_leader_on_silence?`
  activo ve además los grupos suyos que llevan semanas sin registrar, y con
  `watch_newcomers?` un carril aparte de recién llegados que ya faltaron dos
  veces (PLAN.md Etapa 7).

  Contacting someone logs an `Activity` (`kind: :call/:visit/:message`,
  `design_handoff_asistencia/ETAPA_8.md` §4c), which flips the row to
  attended for the current window — that's what makes this a tool and not
  just a board. The buttons and the form are `SgAdminWeb.Components.ContactPanel`,
  the same ones Hoy and the profile use; this screen only reloads when the
  panel reports a change.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.RecentContacts
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{AttendanceAlerts, AttendanceAlertSettings}
  alias SgAdmin.Groups.Queries.GroupSubtree
  alias SgAdminWeb.AlertsComponents
  alias SgAdminWeb.Components.ContactPanel

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user
    profile = socket.assigns.current_profile

    scope_groups =
      Groups.list_groups_led_by!(actor: actor, query: [filter: [leaders: [id: profile.id]]])

    {:ok,
     socket
     |> assign(
       scope_groups: scope_groups,
       admin?: socket.assigns.current_user.admin,
       page_title: "Alertas"
     )
     |> assign_assignable_leaders()
     |> load_alerts()
     |> assign_default_tab()}
  end

  # Open on the first tab that has someone in it.
  defp assign_default_tab(%{assigns: %{alerts: [], followups: [_ | _]}} = socket),
    do: assign(socket, tab: :followup)

  defp assign_default_tab(%{assigns: %{alerts: [], no_data: [_ | _]}} = socket),
    do: assign(socket, tab: :no_data)

  defp assign_default_tab(socket), do: assign(socket, tab: :contact)

  # Candidatos a responsable de seguimiento (ETAPA_9.md §2): todo
  # líder/sub-líder/coordinador activo en el subárbol que el actor ya
  # gestiona — mismo pool que valida `FollowUpOwnerInScope` en la acción.
  defp assign_assignable_leaders(socket) do
    actor = socket.assigns.current_user
    group_ids = GroupSubtree.ids(socket.assigns.scope_groups)

    leaders =
      case group_ids do
        [] ->
          []

        _ ->
          Groups.list_group_memberships!(
            actor: actor,
            query: [
              filter: [
                group_id: [in: group_ids],
                role: [in: SgAdmin.Groups.Roles.leader_roles()],
                active: true
              ],
              load: [:profile]
            ]
          )
          |> Enum.map(& &1.profile)
          |> Enum.uniq_by(& &1.id)
          |> Enum.sort_by(& &1.name)
      end

    assign(socket, assignable_leaders: leaders)
  end

  @impl true
  def handle_event("tab", %{"tab" => tab}, socket) when tab in ~w(contact followup no_data),
    do: {:noreply, assign(socket, tab: String.to_existing_atom(tab))}

  def handle_event("open-case", %{"profile" => profile_id}, socket) do
    case socket.assigns.absence_track do
      nil ->
        {:noreply, socket}

      track ->
        attrs = %{
          profile_id: profile_id,
          track_id: track.id,
          source_note: "Abierto desde Alertas"
        }

        case FollowUp.open_follow_up_case(attrs, actor: socket.assigns.current_user) do
          {:ok, _case} ->
            {:noreply, socket |> put_flash(:info, "Seguimiento abierto.") |> load_alerts()}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "No se pudo abrir el seguimiento.")}
        end
    end
  end

  def handle_event(
        "assign-follow-up-owner",
        %{"profile" => profile_id, "owner_id" => owner_id},
        socket
      ) do
    actor = socket.assigns.current_user

    with {:ok, profile} <- SgAdmin.Accounts.get_profile(profile_id, actor: actor),
         {:ok, _profile} <-
           FollowUp.assign_profile_owner(profile, blank_to_nil(owner_id), actor: actor) do
      {:noreply,
       socket
       |> put_flash(:info, "Responsable de seguimiento actualizado.")
       |> load_alerts()}
    else
      _ -> {:noreply, put_flash(socket, :error, "No se pudo asignar el responsable.")}
    end
  end

  @impl true
  def handle_info({:contact_panel, _event} = message, socket),
    do: {:noreply, message |> ContactPanel.handle_message(socket) |> load_alerts()}

  # --- data ------------------------------------------------------------

  defp load_alerts(%{assigns: %{scope_groups: []}} = socket) do
    assign(socket,
      settings: %AttendanceAlertSettings{},
      alerts: [],
      no_data: [],
      followups: [],
      newcomers: [],
      silent_groups: [],
      contacted: %{},
      follow_up_owners: %{},
      show_group?: false,
      absence_track: nil,
      absence_cases: %{},
      counts: %{disconnecting: 0, dropped_event: 0, no_data: 0}
    )
  end

  # How long a contact-kind activity postpones a followup row before it
  # would resurface (`design_handoff_asistencia/ETAPA_8.md` §3/§7, decided
  # 8b: 3 weeks — the followup lane is already "the leader is on it", so a
  # fresh contact just extends that, it doesn't need alert-window scrutiny).
  @followup_postpone_weeks 3

  defp load_alerts(socket) do
    group_ids = GroupSubtree.ids(socket.assigns.scope_groups)

    %{
      alerts: alerts,
      no_data: no_data,
      followups: all_followups,
      newcomers: newcomers,
      silent_groups: silent_groups,
      settings: settings
    } = AttendanceAlerts.for_groups(group_ids)

    profile_ids = Enum.map(alerts, & &1.profile.id)
    contacted = RecentContacts.by_profile(profile_ids, settings.window_weeks)

    followup_ids = Enum.map(all_followups, & &1.profile.id)
    followup_contacted = RecentContacts.by_profile(followup_ids, @followup_postpone_weeks)
    followups = Enum.reject(all_followups, &Map.has_key?(followup_contacted, &1.profile.id))

    follow_up_owners = follow_up_owners(Enum.uniq(profile_ids ++ followup_ids))

    socket
    |> assign(
      settings: settings,
      alerts: alerts,
      no_data: no_data,
      followups: followups,
      newcomers: newcomers,
      silent_groups: silent_groups,
      contacted: contacted,
      follow_up_owners: follow_up_owners,
      show_group?: length(group_ids) > 1,
      counts: %{
        disconnecting: Enum.count(alerts, &(&1.level == :disconnecting)),
        dropped_event: Enum.count(alerts, &(&1.level == :dropped_event)),
        no_data: no_data |> Enum.map(& &1.profile.id) |> Enum.uniq() |> length()
      }
    )
    |> assign_absence_cases(Enum.uniq(profile_ids ++ followup_ids))
  end

  # The route that «Abrir seguimiento» opens cases in (flagged in
  # /admin/consolidation) and, for the people on screen, the case already open there.
  defp assign_absence_cases(socket, profile_ids) do
    actor = socket.assigns.current_user
    track = Enum.find(FollowUp.list_follow_up_tracks!(actor: actor), & &1.absence_followup?)

    cases =
      if track && profile_ids != [] do
        FollowUp.list_open_follow_up_cases!(
          actor: actor,
          query: [filter: [track_id: track.id, profile_id: [in: profile_ids]]],
          load: [:stage]
        )
        |> Map.new(&{&1.profile_id, &1})
      else
        %{}
      end

    assign(socket, absence_track: track, absence_cases: cases)
  end

  # profile_id => current follow_up_owner Profile (or nil), for the
  # responsable picker on each alert/followup row (ETAPA_9.md §2).
  defp follow_up_owners([]), do: %{}

  defp follow_up_owners(profile_ids) do
    SgAdmin.Accounts.list_profiles!(
      authorize?: false,
      query: [filter: [id: [in: profile_ids]]],
      load: [:follow_up_owner]
    )
    |> Map.new(&{&1.id, &1.follow_up_owner})
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  # --- formatting ----------------------------------------------------

  @impl true
  def render(%{scope_groups: []} = assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title="Alertas"
      active={:alerts}
    >
      <p class="text-sm opacity-70">No lideras ningún grupo todavía.</p>
    </Layouts.dashboard>
    """
  end

  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title="Alertas"
      crumb={"#{@settings.consecutive_absences_threshold} faltas seguidas · #{AlertsComponents.people(length(@alerts))} en alerta"}
      active={:alerts}
    >
      <div class="flex flex-col gap-4">
        <%!-- rule read-out; configured in /admin/alerts --%>
        <AlertsComponents.rule_readout
          admin?={@admin?}
          alerts={@alerts}
          settings={@settings}
        />
        <%!-- newcomers: joined recently, already missed twice --%>
        <AlertsComponents.newcomers newcomers={@newcomers} />
        <%!-- silent groups: a network leader should notice --%>
        <AlertsComponents.silent_groups silent_groups={@silent_groups} />
        <AlertsComponents.tabs
          tab={@tab}
          counts={%{contact: length(@alerts), followup: length(@followups), no_data: @counts.no_data}}
        />
        <AlertsComponents.alert_list
          :if={@tab == :contact}
          alerts={@alerts}
          assignable_leaders={@assignable_leaders}
          contacted={@contacted}
          absence_track={@absence_track}
          absence_cases={@absence_cases}
          current_profile={@current_profile}
          follow_up_owners={@follow_up_owners}
          show_group?={@show_group?}
          actor={@current_user}
        />
        <%!-- followups: away a while, but the leader is already on it --%>
        <AlertsComponents.followups
          :if={@tab == :followup}
          assignable_leaders={@assignable_leaders}
          contacted={@contacted}
          absence_track={@absence_track}
          absence_cases={@absence_cases}
          current_profile={@current_profile}
          follow_up_owners={@follow_up_owners}
          followups={@followups}
          show_group?={@show_group?}
          actor={@current_user}
        />
        <AlertsComponents.no_data_list :if={@tab == :no_data} no_data={@no_data} />
      </div>
    </Layouts.dashboard>
    """
  end
end
