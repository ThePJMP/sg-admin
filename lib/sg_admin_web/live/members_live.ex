defmodule SgAdminWeb.MembersLive do
  @moduledoc """
  Roster management for one `Group`, leader-facing. Adding a member means
  searching the whole church's `Profile` catalog (same pattern as
  `SgAdminWeb.AdminGroupLive`'s "Añadir personas" — adding someone already
  in another group *moves* them here, see `move_to_group/4`) or creating a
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
  require Ash.Query

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Attendance, AttendanceAlerts, Meeting, Membership}
  alias SgAdminWeb.Components.GroupSwitcher
  alias SgAdminWeb.Helpers.EsDate

  def mount(%{"id" => group_id}, _session, socket) do
    {:ok,
     socket
     |> assign(
       group_id: group_id,
       add_modal_open?: false,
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
      Membership
      |> Ash.Query.filter(group_id == ^id)
      |> Ash.Query.load(:profile)
      |> Ash.read!(actor: actor)
      |> Enum.sort_by(&{row_rank(&1), &1.profile.name})

    responsables =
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
      responsables: responsables,
      group_type_settings: group.group_type && group.group_type.settings,
      tracked_events: tracked_events,
      reporting_events: reporting_events,
      member_profile_ids: member_profile_ids,
      catalog: catalog(actor, group.organization_id),
      last_attendance: last_attendance(id),
      registro: registro(id, memberships),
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

  defp catalog(actor, organization_id) do
    current_group =
      Membership
      |> Ash.Query.filter(active == true and approval_status == :approved)
      |> Ash.Query.filter(group.organization_id == ^organization_id)
      |> Ash.Query.load(group: [:parent])
      |> Ash.read!(authorize?: false)
      |> Map.new(fn m ->
        {m.profile_id, {m.group.name, m.group.parent && m.group.parent.name}}
      end)

    Profile
    |> Ash.read!(actor: actor)
    |> Enum.map(fn p ->
      %{
        id: p.id,
        name: p.name,
        norm: norm(p.name),
        meta: catalog_meta(Map.get(current_group, p.id), p)
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  defp catalog_meta({group_name, ancestor_name}, _p) when is_binary(ancestor_name),
    do: "#{group_name} · #{ancestor_name}"

  defp catalog_meta({group_name, _}, _p), do: group_name

  defp catalog_meta(nil, %{inserted_at: inserted_at}),
    do: "Sin grupo · alta #{EsDate.short(DateTime.to_date(inserted_at))}"

  defp norm(string) do
    string
    |> String.normalize(:nfd)
    |> String.replace(~r/[\x{0300}-\x{036f}]/u, "")
    |> String.downcase()
  end

  defp last_attendance(group_id) do
    Attendance
    |> Ash.Query.filter(meeting.group_id == ^group_id and status in [:present, :justified])
    |> Ash.Query.load(:meeting)
    |> Ash.read!(authorize?: false)
    |> Enum.group_by(& &1.profile_id)
    |> Map.new(fn {profile_id, rows} ->
      {profile_id, rows |> Enum.map(& &1.meeting.week_date) |> Enum.max(Date)}
    end)
  end

  defp registro(group_id, memberships) do
    anchor = Date.beginning_of_week(SgAdmin.LocalDate.today())
    cutoff = Date.add(anchor, -7 * 6)

    weeks_with_meeting =
      Meeting
      |> Ash.Query.filter(group_id == ^group_id and week_date >= ^cutoff)
      |> Ash.read!(authorize?: false)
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
        selected ++ [%{id: id, name: params["name"], new?: new_ref?(id)}]
      end

    {:noreply, assign(socket, add_selected: selected)}
  end

  def handle_event("add_search_submit", _params, socket) do
    case add_results(socket.assigns) do
      {:results, rows} ->
        case Enum.find(rows, &(not &1.member? and not &1.selected?)) do
          nil ->
            {:noreply, socket}

          r ->
            selected =
              socket.assigns.add_selected ++ [%{id: r.id, name: r.name, new?: new_ref?(r.id)}]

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
        profile_id = resolve_profile_id(selection, actor)
        move_to_group(profile_id, group_id, kind, actor)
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
     |> put_flash(:info, added_toast(length(added_ids)))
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

  defp new_ref?(id), do: String.starts_with?(id, "new:")

  defp resolve_profile_id(%{new?: true, name: name}, actor) do
    {first_name, last_name} =
      case String.split(String.trim(name), " ", parts: 2) do
        [first] -> {first, ""}
        [first, rest] -> {first, rest}
      end

    Profile
    |> Ash.Changeset.for_create(
      :create_roster_member,
      %{first_name: first_name, paternal_last_name: last_name},
      actor: actor
    )
    |> Ash.create!()
    |> Map.get(:id)
  end

  defp resolve_profile_id(%{id: profile_id}, _actor), do: profile_id

  # Adding someone already in another group *moves* them here: their other
  # active memberships come off, and the row in this group is reactivated (or
  # created). Their attendance history stays untouched.
  defp move_to_group(profile_id, group_id, kind, actor) do
    existing =
      Membership
      |> Ash.Query.filter(profile_id == ^profile_id)
      |> Ash.read!(authorize?: false)

    for m <- existing, m.group_id != group_id, m.active do
      Groups.update_membership!(m, %{active: false}, actor: actor)
    end

    case Enum.find(existing, &(&1.group_id == group_id)) do
      nil ->
        Groups.create_membership!(
          %{profile_id: profile_id, group_id: group_id, role: :member, kind: kind},
          actor: actor
        )

      %{active: true} = m ->
        if m.kind != kind, do: Groups.update_membership!(m, %{kind: kind}, actor: actor), else: m

      m ->
        Groups.update_membership!(m, %{active: true, kind: kind}, actor: actor)
    end
  end

  defp added_toast(1), do: "1 persona se añadió al grupo"
  defp added_toast(n), do: "#{n} personas se añadieron al grupo"

  defp add_cta([]), do: "Añadir al grupo"
  defp add_cta([_]), do: "Añadir 1 persona al grupo"
  defp add_cta(selected), do: "Añadir #{length(selected)} personas al grupo"

  # {:empty_query, catalog_size} | {:no_results, typed} | {:results, [row]}
  defp add_results(assigns) do
    typed = String.trim(assigns.add_query)
    query = norm(typed)

    if query == "" do
      {:empty_query, length(assigns.catalog)}
    else
      selected_ids = MapSet.new(assigns.add_selected, & &1.id)

      rows =
        assigns.catalog
        |> Enum.filter(&String.contains?(&1.norm, query))
        |> Enum.map(fn c ->
          %{
            id: c.id,
            name: c.name,
            meta: c.meta,
            member?: MapSet.member?(assigns.member_profile_ids, c.id),
            selected?: MapSet.member?(selected_ids, c.id)
          }
        end)

      if rows == [], do: {:no_results, typed}, else: {:results, rows}
    end
  end

  defp can_approve?(membership, actor) do
    membership
    |> Ash.Changeset.for_update(:approve, %{}, actor: actor)
    |> Ash.can?(actor)
  end

  defp access_label(%{profile: %{user_id: user_id}} = m) when not is_nil(user_id) do
    case m.role do
      :leader -> "Líder de grupo"
      :sub_leader -> "Sub-líder"
      :coordinator -> "Coordinador"
      _ -> "Con acceso"
    end
  end

  defp access_label(_), do: nil

  defp responsable_status(%{profile: %{user_id: user_id}} = m) when not is_nil(user_id),
    do: {:tag, access_label(m)}

  defp responsable_status(%{role: :leader}), do: {:alert, "Sin cuenta: no puede registrar"}
  defp responsable_status(_m), do: {:tag, "Sin cuenta"}

  defp at_risk_date?(nil), do: true
  defp at_risk_date?(%Date{} = date), do: Date.diff(SgAdmin.LocalDate.today(), date) > 21

  defp since_label(%DateTime{} = inserted_at) do
    date = DateTime.to_date(inserted_at)
    if date == SgAdmin.LocalDate.today(), do: "hoy", else: EsDate.short(date)
  end

  # single-source-of-truth for which action(s) a row's trailing cell shows.
  defp row_state(%{approval_status: :pending}), do: :pending
  defp row_state(%{kind: :guest}), do: :guest
  defp row_state(%{active: true}), do: :active
  defp row_state(_), do: :inactive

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
              <div>
                <div class="flex items-start justify-between gap-4">
                  <div>
                    <div class="flex items-center gap-2">
                      <GroupSwitcher.mobile_trigger
                        rows={@switcher_rows}
                        current_group_name={@group.name}
                      />
                      <p class="text-xs font-semibold uppercase tracking-wide text-primary">
                        Miembros
                      </p>
                    </div>
                    <h2 class="text-xl font-bold">{@group.name}</h2>
                  </div>
                  <button
                    type="button"
                    phx-click="open_add_modal"
                    class="btn btn-primary btn-sm whitespace-nowrap"
                  >
                    Añadir personas
                  </button>
                </div>

                <div class="mt-4 flex flex-wrap gap-2">
                  <.link navigate={~p"/groups/#{@group.id}/dashboard"} class="btn btn-soft btn-sm">
                    Panel del grupo
                  </.link>
                  <.link
                    :for={event <- @tracked_events}
                    navigate={~p"/events/#{event.id}/dashboard"}
                    class="btn btn-soft btn-sm"
                  >
                    Panel · {event.title || "Evento"}
                  </.link>
                  <.link navigate={~p"/groups/#{@group.id}/attendance"} class="btn btn-soft btn-sm">
                    Tomar asistencia
                  </.link>
                </div>
              </div>

              <section>
                <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                  Responsables
                </h3>
                <p class="mt-1 max-w-[56ch] text-xs text-base-content/70">
                  Un grupo puede tener varios. Los nombres de los roles los define
                  <%= if @group.group_type do %>
                    el tipo <strong class="text-base-content">{@group.group_type.name}</strong>.
                  <% else %>
                    el tipo de grupo.
                  <% end %>
                </p>

                <div class="mt-2 rounded-lg border border-base-300 bg-base-100">
                  <div
                    :for={{role, people} <- @responsables}
                    class="flex gap-4 border-b border-base-200 px-4 py-3.5 last:border-0"
                  >
                    <div class="w-[104px] flex-none pt-0.5 text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                      {SgAdminWeb.RoleLabels.role_label(@group_type_settings, role)}
                    </div>
                    <div class="min-w-0 flex-1 space-y-1">
                      <p :if={people == []} class="text-sm text-base-content/70">Sin asignar</p>
                      <div :for={m <- people} class="flex flex-wrap items-center gap-2">
                        <span class="text-sm font-semibold">{m.profile.name}</span>
                        <% {kind, text} = responsable_status(m) %>
                        <SgAdminWeb.AdminComponents.admin_pill kind={kind}>
                          {text}
                        </SgAdminWeb.AdminComponents.admin_pill>
                      </div>
                    </div>
                  </div>
                </div>
              </section>

              <section>
                <div class="mb-3">
                  <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                    Personas del grupo
                  </h3>
                  <p class="mt-1 max-w-[56ch] text-xs text-base-content/70">
                    Quiénes aparecen en la lista cuando este grupo toma asistencia. Sacar a alguien no
                    borra su historial: deja de contar desde la fecha del cambio.
                  </p>
                </div>

                <div class="overflow-x-auto rounded-lg border border-base-300 bg-base-100">
                  <table class="w-full min-w-[640px] text-[13px]">
                    <thead>
                      <tr class="text-[11px] font-semibold text-base-content/70 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-3 [&>th]:py-2.5 [&>th:first-child]:pl-4">
                        <th class="text-left">Nombre</th>
                        <th class="text-left">Rol</th>
                        <th class="text-left">Acceso</th>
                        <th class="text-left">Última asist.</th>
                        <th></th>
                      </tr>
                    </thead>
                    <tbody>
                      <tr
                        :for={m <- @memberships}
                        class={[
                          "[&>td]:border-b [&>td]:border-base-200 [&>td]:px-3 [&>td]:py-2.5 [&>td:first-child]:pl-4 last:[&>td]:border-0",
                          row_state(m) == :inactive && "opacity-50"
                        ]}
                      >
                        <td>
                          <div class="flex flex-wrap items-center gap-2">
                            <SgAdminWeb.AdminComponents.admin_name_link navigate={
                              ~p"/profiles/#{m.profile_id}"
                            }>
                              <span class="font-semibold">{m.profile.name}</span>
                            </SgAdminWeb.AdminComponents.admin_name_link>
                            <span :if={m.kind == :guest} class="badge badge-sm badge-info">invitado</span>
                            <span
                              :if={m.approval_status == :pending}
                              class="badge badge-sm badge-warning"
                            >
                              pendiente
                            </span>
                            <span
                              :if={m.approval_status == :rejected}
                              class="badge badge-sm badge-error"
                            >
                              rechazado
                            </span>
                            <span
                              :if={MapSet.member?(@just_added_ids, m.profile_id)}
                              class="inline-block bg-error px-1.5 py-0.5 text-[11px] font-bold uppercase tracking-wide text-error-content"
                            >
                              Recién añadida
                            </span>
                          </div>
                          <div class="mt-0.5 text-xs text-base-content/70">
                            Desde {since_label(m.inserted_at)}
                          </div>
                        </td>
                        <td>
                          <form id={"role-#{m.id}"} phx-change="set_role" phx-value-id={m.id}>
                            <select
                              aria-label="Rol"
                              name="role"
                              class="h-8 rounded-[7px] border border-base-300 bg-base-100 px-2 text-[13px]"
                            >
                              <option
                                :for={r <- [:member, :sub_leader, :leader, :coordinator]}
                                value={r}
                                selected={m.role == r}
                              >
                                {SgAdminWeb.RoleLabels.role_label(@group_type_settings, r)}
                              </option>
                            </select>
                          </form>
                        </td>
                        <td>
                          <SgAdminWeb.AdminComponents.admin_pill kind={
                            if access_label(m), do: :tag, else: :plain
                          }>
                            {access_label(m) || "Sin acceso"}
                          </SgAdminWeb.AdminComponents.admin_pill>
                        </td>
                        <td>
                          <% last = Map.get(@last_attendance, m.profile_id) %>
                          <SgAdminWeb.AdminComponents.admin_pill kind={
                            if last && !at_risk_date?(last), do: :plain, else: :alert
                          }>
                            {(last && EsDate.short(last)) || "Nunca"}
                          </SgAdminWeb.AdminComponents.admin_pill>
                        </td>
                        <td class="whitespace-nowrap text-right">
                          <div
                            :if={row_state(m) == :pending}
                            class="flex items-center justify-end gap-3"
                          >
                            <button
                              :if={can_approve?(m, @current_user)}
                              phx-click="approve"
                              phx-value-id={m.id}
                              class="btn btn-primary btn-xs"
                            >
                              Aprobar
                            </button>
                            <button
                              :if={can_approve?(m, @current_user)}
                              phx-click="reject"
                              phx-value-id={m.id}
                              class="btn btn-ghost btn-xs"
                            >
                              Rechazar
                            </button>
                          </div>

                          <div
                            :if={row_state(m) == :guest}
                            class="flex items-center justify-end gap-3"
                          >
                            <button
                              phx-click="convert_to_member"
                              phx-value-id={m.id}
                              class="btn btn-primary btn-xs"
                            >
                              Convertir a miembro
                            </button>
                          </div>

                          <div
                            :if={row_state(m) == :active && @pending_remove_id != m.id}
                            class="flex items-center justify-end gap-3"
                          >
                            <button
                              phx-click="ask_remove"
                              phx-value-id={m.id}
                              class="link link-hover text-sm text-base-content/70"
                            >
                              Sacar
                            </button>
                          </div>
                          <div
                            :if={row_state(m) == :active && @pending_remove_id == m.id}
                            class="flex items-center justify-end gap-2"
                          >
                            <span class="text-sm text-base-content/70">¿Sacar del grupo?</span>
                            <button
                              phx-click="do_remove"
                              phx-value-id={m.id}
                              class="btn btn-error btn-xs"
                            >
                              Sí, sacar
                            </button>
                            <button phx-click="cancel_remove" class="btn btn-outline btn-xs">No</button>
                          </div>

                          <div
                            :if={row_state(m) == :inactive}
                            class="flex items-center justify-end gap-3"
                          >
                            <button
                              phx-click="reactivate"
                              phx-value-id={m.id}
                              class="btn btn-ghost btn-xs"
                            >
                              Reactivar
                            </button>
                          </div>
                        </td>
                      </tr>
                      <tr :if={@memberships == []}>
                        <td colspan="5" class="px-4 py-8 text-center text-sm text-base-content/70">
                          Nadie en el grupo todavía.
                        </td>
                      </tr>
                    </tbody>
                  </table>
                </div>
              </section>
            </div>

            <aside class="space-y-5">
              <div class="rounded-lg border border-base-300 bg-base-100 p-4">
                <div class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                  Eventos que reporta
                </div>
                <p :if={@reporting_events == []} class="mt-2 text-sm text-base-content/70">
                  Ninguno todavía.
                </p>
                <ul :if={@reporting_events != []} class="mt-2 space-y-1">
                  <li :for={title <- @reporting_events} class="text-sm font-semibold">{title}</li>
                </ul>
              </div>

              <div class="rounded-lg border border-base-300 bg-base-100 p-4">
                <div class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                  Registro
                </div>
                <dl class="mt-2 space-y-2 text-sm">
                  <div class="flex items-center justify-between">
                    <dt class="text-base-content/70">Reuniones · últimas {@registro.window} sem.</dt>
                    <dd class="font-semibold">{@registro.weeks_with_meeting}/{@registro.window}</dd>
                  </div>
                  <div class="flex items-center justify-between">
                    <dt class="text-base-content/70">Personas activas</dt>
                    <dd class="font-semibold">{@registro.active_people}</dd>
                  </div>
                  <div class="flex items-center justify-between">
                    <dt class="text-base-content/70">En alerta</dt>
                    <dd class="font-semibold">{@registro.at_risk}</dd>
                  </div>
                </dl>
              </div>
            </aside>
          </div>
        </div>
      </div>

      <GroupSwitcher.sheet
        open={@group_switcher_open}
        rows={@switcher_rows}
        current_group_id={@group.id}
      />

      <div
        :if={@add_modal_open?}
        class="fixed inset-0 z-50 flex items-start justify-center bg-black/50 p-6 sm:p-12"
        phx-window-keydown="close_add_modal"
        phx-key="escape"
      >
        <div class="flex max-h-full w-full max-w-[620px] flex-col rounded-lg bg-base-100 shadow-xl">
          <div class="p-6 pb-0">
            <h2 class="text-xl font-extrabold tracking-tight">
              Añadir personas a {@group.name}
            </h2>
            <p class="mt-2 text-sm text-base-content/70">
              Busca a quien ya existe en la iglesia. Si alguien está en otro grupo, añadirlo aquí lo
              mueve a este.
            </p>

            <div class="mt-4 flex items-center gap-2">
              <span class="text-xs font-semibold text-base-content/70">Añadir como</span>
              <button
                type="button"
                phx-click="set_add_kind"
                phx-value-kind="member"
                class={[
                  "rounded-full px-3 py-1 text-xs font-semibold",
                  (@add_kind == :member && "bg-primary text-primary-content") || "bg-base-200"
                ]}
              >
                Miembro
              </button>
              <button
                type="button"
                phx-click="set_add_kind"
                phx-value-kind="guest"
                class={[
                  "rounded-full px-3 py-1 text-xs font-semibold",
                  (@add_kind == :guest && "bg-primary text-primary-content") || "bg-base-200"
                ]}
              >
                Invitado
              </button>
            </div>

            <div :if={@add_selected != []} class="mt-4 flex flex-wrap gap-2">
              <button
                :for={s <- @add_selected}
                type="button"
                phx-click="toggle_add_select"
                phx-value-id={s.id}
                phx-value-name={s.name}
                class="inline-flex items-center gap-2 bg-neutral px-2.5 py-1.5 text-[13px] font-semibold text-neutral-content hover:bg-error hover:text-error-content"
              >
                {s.name} <span class="opacity-70">×</span>
              </button>
            </div>

            <form
              id="add-search-form"
              phx-change="add_search"
              phx-submit="add_search_submit"
              class="mt-4"
            >
              <input
                type="text"
                name="q"
                value={@add_query}
                autocomplete="off"
                phx-debounce="150"
                placeholder="Buscar por nombre"
                class="w-full rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 py-2.5 text-sm"
              />
            </form>
          </div>

          <div class="mt-4 min-h-[120px] flex-1 overflow-y-auto border-y border-base-300">
            <% results = add_results(assigns) %>
            <div
              :if={match?({:empty_query, _}, results)}
              class="px-6 py-6 text-sm text-base-content/70"
            >
              Escribe para buscar entre las {elem(results, 1)} personas de la iglesia.
            </div>

            <div :if={match?({:no_results, _}, results)} class="px-6 py-6">
              <p class="text-sm text-base-content/80">
                No hay nadie llamado <strong>«{elem(results, 1)}»</strong> en la iglesia.
              </p>
              <button type="button" phx-click="add_create_new" class="btn btn-outline btn-sm mt-3.5">
                Crear persona nueva con ese nombre
              </button>
            </div>

            <div :if={match?({:results, _}, results)}>
              <div :for={r <- elem(results, 1)} class="border-b border-base-200 last:border-0">
                <button
                  :if={!r.member?}
                  type="button"
                  phx-click="toggle_add_select"
                  phx-value-id={r.id}
                  phx-value-name={r.name}
                  class="flex w-full items-center gap-3 px-6 py-2.5 text-left hover:bg-base-200"
                >
                  <span class={[
                    "flex h-[19px] w-[19px] flex-none items-center justify-center border text-xs font-extrabold",
                    (r.selected? && "border-error bg-error text-error-content") ||
                      "border-base-content/70"
                  ]}>
                    {if r.selected?, do: "✓"}
                  </span>
                  <span class="min-w-0 flex-1">
                    <span class="block text-sm font-semibold">{r.name}</span>
                    <span class="block text-xs text-base-content/70">{r.meta}</span>
                  </span>
                </button>
                <div :if={r.member?} class="flex items-center gap-3 px-6 py-2.5 opacity-45">
                  <span class="h-[19px] w-[19px] flex-none border border-base-content/40"></span>
                  <span class="min-w-0 flex-1">
                    <span class="block text-sm font-semibold">{r.name}</span>
                    <span class="block text-xs text-base-content/70">Ya está en el grupo</span>
                  </span>
                </div>
              </div>
            </div>
          </div>

          <div class="flex items-center gap-2.5 p-6">
            <button
              type="button"
              phx-click="confirm_add"
              disabled={@add_selected == []}
              class="btn btn-primary btn-sm"
            >
              {add_cta(@add_selected)}
            </button>
            <button type="button" phx-click="close_add_modal" class="btn btn-outline btn-sm">
              Cancelar
            </button>
          </div>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end
end
