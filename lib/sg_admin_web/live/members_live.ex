defmodule SgAdminWeb.MembersLive do
  @moduledoc """
  Roster management for one `Group`, leader-facing. Adding a member means
  searching the whole church's `Profile` catalog (same pattern as
  `SgAdminWeb.AdminGroupLive`'s "Añadir personas" — adding someone already
  in another group *moves* them here, see `GroupRoster.move_to_group/4`) or creating a
  new roster-only `Profile` inline (no linked `User`) via "Crear persona
  nueva". The same flow adds a `kind: :guest` row instead — someone the
  group is following who isn't a member yet; "Convertir a miembro" promotes
  them later (`SgAdmin.Groups.Membership.convert_to_member`).

  Unlike the admin screen, this one shows the *whole* membership lifecycle
  (pending suggestions, guests, inactive people), not just approved/active
  rows — a leader needs to act on all of it. It never exposes changing the
  group's own name/type/parent or archiving it: those are structural
  decisions that stay in `/admin`, even though the underlying `Group`
  policy would technically allow a recursive leader to make them too.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups
  alias SgAdmin.Groups.AttendanceAlerts
  alias SgAdminWeb.Components.GroupSwitcher
  alias SgAdminWeb.GroupRosterComponents
  alias SgAdminWeb.MembersComponents
  alias SgAdminWeb.Helpers.GroupRoster

  def mount(%{"id" => group_id} = params, _session, socket) do
    {:ok,
     socket
     |> assign(
       group_id: group_id,
       # `?add=1` lo usa el botón «Añadir persona» de Asistencia.
       add_modal_open?: params["add"] == "1",
       add_query: "",
       add_selected: [],
       add_kind: :member,
       pending_remove_id: nil,
       just_added_ids: MapSet.new(),
       group_switcher_open: false
     )
     |> load()}
  end

  defp load(socket) do
    actor = socket.assigns.current_user
    id = socket.assigns.group_id

    group = Groups.get_group!(id, actor: actor, load: [:group_type])

    memberships =
      Groups.list_group_memberships!(
        actor: actor,
        query: [filter: [group_id: id]],
        load: [:profile]
      )
      |> Enum.sort_by(&{row_rank(&1), &1.profile.name})

    leadership =
      for role <- [:coordinator, :leader, :sub_leader] do
        {role,
         Enum.filter(
           memberships,
           &(&1.role == role and &1.active and &1.approval_status == :approved)
         )}
      end

    tracked_events =
      Groups.list_events!(
        actor: actor,
        query: [filter: [group_id: group.id, tracks_attendance?: true]]
      )

    reporting_events =
      if group.group_type_id do
        Groups.list_events!(
          actor: actor,
          query: [filter: [reporting_group_type_id: group.group_type_id]]
        )
        |> Enum.map(&(&1.title || "Evento"))
        |> Enum.sort()
      else
        []
      end

    member_profile_ids = MapSet.new(memberships, & &1.profile_id)

    socket
    |> assign(
      group: group,
      memberships: memberships,
      leadership: leadership,
      group_type_settings: group.group_type && group.group_type.settings,
      tracked_events: tracked_events,
      reporting_events: reporting_events,
      member_profile_ids: member_profile_ids,
      catalog: GroupRoster.catalog(actor, group.organization_id),
      last_attendance: GroupRoster.last_attendance(id),
      attendance_record: attendance_record(id, memberships),
      switcher_rows: switcher_rows(actor, group.id),
      page_title: "Miembros — #{group.name}"
    )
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
        path: ~p"/groups/#{group.id}/members"
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  # Pending suggestions first (need action), then active, then inactive last.
  defp row_rank(%{approval_status: :pending}), do: 0
  defp row_rank(%{active: true}), do: 1
  defp row_rank(_), do: 2

  defp attendance_record(group_id, memberships) do
    anchor = Date.beginning_of_week(SgAdmin.LocalDate.today())
    cutoff = Date.add(anchor, -7 * 6)

    weeks_with_meeting =
      Groups.list_group_meetings!(
        authorize?: false,
        query: [filter: [group_id: group_id, week_date: [greater_than_or_equal: cutoff]]]
      )
      |> Enum.map(& &1.week_date)
      |> Enum.uniq()
      |> length()

    at_risk = AttendanceAlerts.for_groups([group_id]).alerts |> length()

    active_members =
      memberships
      |> Enum.filter(&(&1.active and &1.approval_status == :approved))
      |> Enum.uniq_by(& &1.profile_id)

    %{
      weeks_with_meeting: weeks_with_meeting,
      window: 6,
      active_people: length(active_members),
      at_risk: at_risk
    }
  end

  # --- events: search-based "add people" modal ------------------------------

  def handle_event("open_group_switcher", _params, socket) do
    {:noreply, assign(socket, group_switcher_open: true)}
  end

  def handle_event("close_group_switcher", _params, socket) do
    {:noreply, assign(socket, group_switcher_open: false)}
  end

  def handle_event("open_add_modal", _params, socket) do
    {:noreply,
     assign(socket, add_modal_open?: true, add_query: "", add_selected: [], add_kind: :member)}
  end

  def handle_event("close_add_modal", _params, socket) do
    {:noreply, assign(socket, add_modal_open?: false)}
  end

  def handle_event("add_search", %{"q" => q}, socket) do
    {:noreply, assign(socket, add_query: q)}
  end

  def handle_event("set_add_kind", %{"kind" => kind}, socket) do
    {:noreply, assign(socket, add_kind: String.to_existing_atom(kind))}
  end

  def handle_event("toggle_add_select", %{"id" => id} = params, socket) do
    selected = socket.assigns.add_selected

    selected =
      if Enum.any?(selected, &(&1.id == id)) do
        Enum.reject(selected, &(&1.id == id))
      else
        selected ++ [%{id: id, name: params["name"], new?: GroupRoster.new_ref?(id)}]
      end

    {:noreply, assign(socket, add_selected: selected)}
  end

  def handle_event("add_search_submit", _params, socket) do
    case GroupRoster.add_results(socket.assigns) do
      {:results, rows} ->
        case Enum.find(rows, &(not &1.member? and not &1.selected?)) do
          nil ->
            {:noreply, socket}

          r ->
            selected =
              socket.assigns.add_selected ++
                [%{id: r.id, name: r.name, new?: GroupRoster.new_ref?(r.id)}]

            {:noreply, assign(socket, add_selected: selected)}
        end

      {:no_results, _} ->
        handle_event("add_create_new", %{}, socket)

      {:empty_query, _} ->
        {:noreply, socket}
    end
  end

  def handle_event("add_create_new", _params, socket) do
    name = String.trim(socket.assigns.add_query)
    id = "new:" <> name

    selected =
      if name == "" or Enum.any?(socket.assigns.add_selected, &(&1.id == id)) do
        socket.assigns.add_selected
      else
        socket.assigns.add_selected ++ [%{id: id, name: name, new?: true}]
      end

    {:noreply, assign(socket, add_selected: selected, add_query: "")}
  end

  def handle_event("confirm_add", _params, socket) do
    actor = socket.assigns.current_user
    group_id = socket.assigns.group_id
    kind = socket.assigns.add_kind

    added_ids =
      for selection <- socket.assigns.add_selected do
        profile_id = GroupRoster.resolve_profile_id(selection, actor)
        GroupRoster.move_to_group(profile_id, group_id, actor, kind: kind)
        profile_id
      end

    {:noreply,
     socket
     |> assign(
       add_modal_open?: false,
       add_query: "",
       add_selected: [],
       add_kind: :member,
       just_added_ids: MapSet.union(socket.assigns.just_added_ids, MapSet.new(added_ids))
     )
     |> put_flash(:info, GroupRoster.added_toast(length(added_ids)))
     |> load()}
  end

  # --- events: membership actions -------------------------------------------

  def handle_event("set_role", %{"id" => id, "role" => role}, socket) do
    actor = socket.assigns.current_user
    membership = Enum.find(socket.assigns.memberships, &(&1.id == id))

    Groups.update_membership!(membership, %{role: String.to_existing_atom(role)}, actor: actor)

    {:noreply, load(socket)}
  end

  def handle_event("convert_to_member", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    membership = Enum.find(socket.assigns.memberships, &(&1.id == id))

    Groups.convert_guest_to_member!(membership, actor: actor)

    {:noreply, socket |> put_flash(:info, "Convertido a miembro") |> load()}
  end

  def handle_event("approve", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    membership = Enum.find(socket.assigns.memberships, &(&1.id == id))

    Groups.approve_membership!(membership, actor: actor)

    {:noreply, socket |> put_flash(:info, "Miembro aprobado") |> load()}
  end

  def handle_event("reject", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    membership = Enum.find(socket.assigns.memberships, &(&1.id == id))

    Groups.reject_membership!(membership, actor: actor)

    {:noreply, socket |> put_flash(:info, "Sugerencia rechazada") |> load()}
  end

  def handle_event("ask_remove", %{"id" => id}, socket) do
    {:noreply, assign(socket, pending_remove_id: id)}
  end

  def handle_event("cancel_remove", _params, socket) do
    {:noreply, assign(socket, pending_remove_id: nil)}
  end

  def handle_event("do_remove", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    membership = Enum.find(socket.assigns.memberships, &(&1.id == id))

    Groups.update_membership!(membership, %{active: false}, actor: actor)

    {:noreply, socket |> assign(pending_remove_id: nil) |> load()}
  end

  def handle_event("reactivate", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    membership = Enum.find(socket.assigns.memberships, &(&1.id == id))

    Groups.update_membership!(membership, %{active: true}, actor: actor)

    {:noreply, load(socket)}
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
          <div class="mx-auto grid max-w-5xl grid-cols-1 gap-6 lg:grid-cols-[minmax(0,1fr)_280px]">
            <div class="min-w-0 space-y-8">
              <MembersComponents.group_header
                group={@group}
                switcher_rows={@switcher_rows}
                tracked_events={@tracked_events}
              />

              <GroupRosterComponents.leadership_section
                group={@group}
                group_type_settings={@group_type_settings}
                leadership={@leadership}
              />

              <MembersComponents.people_section
                current_user={@current_user}
                group_type_settings={@group_type_settings}
                just_added_ids={@just_added_ids}
                last_attendance={@last_attendance}
                memberships={@memberships}
                pending_remove_id={@pending_remove_id}
              />
            </div>

            <MembersComponents.attendance_record_card
              attendance_record={@attendance_record}
              reporting_events={@reporting_events}
            />
          </div>
        </div>
      </div>

      <GroupSwitcher.sheet
        open={@group_switcher_open}
        rows={@switcher_rows}
        current_group_id={@group.id}
      />

      <GroupRosterComponents.add_people_modal
        add_kind={@add_kind}
        add_modal_open?={@add_modal_open?}
        add_query={@add_query}
        add_selected={@add_selected}
        catalog={@catalog}
        group={@group}
        member_profile_ids={@member_profile_ids}
      />
    </Layouts.dashboard>
    """
  end
end
