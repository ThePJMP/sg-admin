defmodule SgAdminWeb.AdminGroupLive do
  @moduledoc """
  Detalle de un grupo (`/admin/groups/:id`) — `design_handoff_admin` §§
  "Detalle de grupo" y "5b. Personas del grupo". Quién lo lidera y quién lo
  compone: el tipo decide a qué eventos responde, el grupo solo decide quién
  está dentro.

  **Responsables** lista los tres roles de liderazgo (coordinador, líder,
  sublíder), cada uno con sus personas — un grupo puede tener varias en cada
  rol. Los nombres de los roles salen del `GroupType`
  (`RoleLabels.role_label/2`); el rol se cambia desde el
  `<select>` de cada fila de la tabla (`set_role`), sin degradar a nadie más.
  Un líder sin usuario se marca en rojo ("no puede registrar").

  Añadir personas pasa por un modal que busca sobre el catálogo completo de la
  iglesia (comparación sin acentos ni mayúsculas) y solo ofrece "crear persona
  nueva" cuando la búsqueda no devuelve nada; sacar del grupo se confirma en la
  propia fila, sin modal. Estilo DaisyUI como el resto del panel, no las reglas
  de 2px del mockup.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.Groups

  alias SgAdmin.Groups.{
    Attendance,
    AttendanceAlerts,
    Event,
    Group,
    GroupType,
    Meeting,
    Membership
  }

  alias SgAdminWeb.Helpers.EsDate

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    {:ok,
     socket
     |> assign(
       group_id: id,
       moving?: false,
       add_modal_open?: false,
       add_query: "",
       add_selected: [],
       pending_remove_id: nil,
       just_added_ids: MapSet.new(),
       dialog: nil,
       dialog_typed: ""
     )
     |> load()}
  end

  defp load(socket) do
    actor = socket.assigns.current_user
    id = socket.assigns.group_id

    group =
      Group
      |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.load([:group_type, parent: [:group_type]])
      |> Ash.read_one!()

    memberships =
      Membership
      |> Ash.Query.filter(group_id == ^id and approval_status == :approved and active == true)
      |> Ash.Query.load(profile: [:user])
      |> Ash.read!(actor: actor, authorize?: false)
      |> Enum.sort_by(&{role_rank(&1.role), &1.profile.name})

    # design "Responsables": every leadership role, each with its people
    # (roles are named by the GroupType — see role_label/2).
    responsables =
      for role <- [:coordinator, :leader, :sub_leader] do
        {role, Enum.filter(memberships, &(&1.role == role))}
      end

    type_options =
      GroupType
      |> Ash.Query.filter(organization_id == ^group.organization_id)
      |> Ash.read!(actor: actor)
      |> Enum.sort_by(& &1.name)

    # Candidates for "Dentro de": any group in the org except this one and
    # its own descendants (moving under a descendant would make a cycle).
    # The GroupType nesting rules are enforced by the update action.
    excluded = MapSet.new(SgAdmin.Groups.Queries.GroupSubtree.ids([group]))

    parent_options =
      Group
      |> Ash.Query.filter(organization_id == ^group.organization_id)
      |> Ash.Query.load(:group_type)
      |> Ash.read!(actor: actor)
      |> Enum.reject(&MapSet.member?(excluded, &1.id))
      |> Enum.map(fn g ->
        %{id: g.id, label: (g.group_type && "#{g.name} · #{g.group_type.name}") || g.name}
      end)
      |> Enum.sort_by(& &1.label)

    reporting_events =
      if group.group_type_id do
        Event
        |> Ash.Query.filter(reporting_group_type_id == ^group.group_type_id)
        |> Ash.read!(actor: actor)
        |> Enum.map(&(&1.title || "Evento"))
        |> Enum.sort()
      else
        []
      end

    member_profile_ids = MapSet.new(memberships, & &1.profile_id)

    socket
    |> assign(
      page_title: group.name,
      group: group,
      memberships: memberships,
      responsables: responsables,
      group_type_settings: group.group_type && group.group_type.settings,
      type_options: type_options,
      parent_options: parent_options,
      reporting_events: reporting_events,
      member_profile_ids: member_profile_ids,
      catalog: catalog(actor, group.organization_id),
      last_attendance: last_attendance(id),
      registro: registro(id, memberships),
      form:
        to_form(%{
          "name" => group.name,
          "group_type_id" => group.group_type_id
        })
    )
  end

  # Every profile in the church, each tagged with the line that tells two
  # homonyms apart: current group · red, or "Sin grupo · alta <fecha>".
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

  defp catalog_meta({group_name, red_name}, _p) when is_binary(red_name),
    do: "#{group_name} · #{red_name}"

  defp catalog_meta({group_name, _}, _p), do: group_name

  defp catalog_meta(nil, %{inserted_at: inserted_at}),
    do: "Sin grupo · alta #{EsDate.short(DateTime.to_date(inserted_at))}"

  defp norm(string) do
    string
    |> String.normalize(:nfd)
    |> String.replace(~r/[\x{0300}-\x{036f}]/u, "")
    |> String.downcase()
  end

  # profile_id => most recent week with a present/justified mark in this group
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

    at_risk =
      AttendanceAlerts.for_groups([group_id]).alerts
      |> length()

    %{
      weeks_with_meeting: weeks_with_meeting,
      window: 6,
      active_people: memberships |> Enum.uniq_by(& &1.profile_id) |> length(),
      at_risk: at_risk
    }
  end

  @impl true
  def handle_event("dialog_open", %{"which" => which}, socket) do
    {:noreply,
     assign(socket, dialog: group_dialog(which, socket.assigns.group), dialog_typed: "")}
  end

  def handle_event("dialog_close", _params, socket), do: {:noreply, assign(socket, dialog: nil)}

  def handle_event("dialog_type", %{"confirmation" => value}, socket) do
    {:noreply, assign(socket, dialog_typed: value)}
  end

  def handle_event("save", %{"name" => name} = params, socket) do
    actor = socket.assigns.current_user

    attrs = %{
      name: name,
      group_type_id: blank(params["group_type_id"])
    }

    case Groups.update_group(socket.assigns.group, attrs, actor: actor) do
      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, "Grupo guardado") |> load()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo guardar: revisa el tipo de grupo.")}
    end
  end

  # "Dentro de": move this group under another (or up to the organization).
  # A group's parent isn't always a "red" — it can sit inside any group whose
  # type allows it, so we show the actual container, not a network field.
  def handle_event("toggle_move", _params, socket) do
    {:noreply, assign(socket, moving?: !socket.assigns.moving?)}
  end

  def handle_event("move", %{"parent_id" => parent_id}, socket) do
    actor = socket.assigns.current_user

    case Groups.update_group(socket.assigns.group, %{parent_id: blank(parent_id)}, actor: actor) do
      {:ok, _} ->
        {:noreply, socket |> assign(moving?: false) |> put_flash(:info, "Grupo movido") |> load()}

      {:error, _} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "Ahí no puede ir: el tipo de destino no admite grupos de este tipo."
         )}
    end
  end

  # A group can have several people in each role; changing one row's role
  # never touches another's (no demotion — that was the old single-leader
  # model). "Responsables" is the read-out; this is where it's set.
  def handle_event("set_role", %{"id" => membership_id, "role" => role}, socket)
      when role in ~w(member sub_leader leader coordinator) do
    actor = socket.assigns.current_user
    membership = Enum.find(socket.assigns.memberships, &(&1.id == membership_id))

    Groups.update_membership!(membership, %{role: String.to_existing_atom(role)}, actor: actor)

    {:noreply,
     socket
     |> put_flash(:info, "#{membership.profile.name}: rol actualizado")
     |> load()}
  end

  # --- Sacar del grupo: confirmación en la propia fila, sin modal --------------

  def handle_event("ask_remove", %{"id" => membership_id}, socket) do
    {:noreply, assign(socket, pending_remove_id: membership_id)}
  end

  def handle_event("cancel_remove", _params, socket) do
    {:noreply, assign(socket, pending_remove_id: nil)}
  end

  def handle_event("do_remove", %{"id" => membership_id}, socket) do
    actor = socket.assigns.current_user
    membership = Enum.find(socket.assigns.memberships, &(&1.id == membership_id))
    Groups.update_membership!(membership, %{active: false}, actor: actor)

    {:noreply,
     socket
     |> assign(pending_remove_id: nil)
     |> put_flash(
       :info,
       "#{membership.profile.name} salió del grupo · su historial anterior se conserva"
     )
     |> load()}
  end

  # --- Añadir personas: modal -------------------------------------------------

  def handle_event("open_add_modal", _params, socket) do
    {:noreply, assign(socket, add_modal_open?: true, add_query: "", add_selected: [])}
  end

  def handle_event("close_add_modal", _params, socket) do
    {:noreply, assign(socket, add_modal_open?: false, add_query: "", add_selected: [])}
  end

  def handle_event("add_search", %{"q" => query}, socket) do
    {:noreply, assign(socket, add_query: query)}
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

  # Enter in the search field: pick the first person not already in the group or
  # selected; if the name matches nobody, fall through to "create new".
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

    added_ids =
      for selection <- socket.assigns.add_selected do
        profile_id = resolve_profile_id(selection, actor)
        move_to_group(profile_id, group_id, actor)
        profile_id
      end

    {:noreply,
     socket
     |> assign(
       add_modal_open?: false,
       add_query: "",
       add_selected: [],
       just_added_ids: MapSet.union(socket.assigns.just_added_ids, MapSet.new(added_ids))
     )
     |> put_flash(:info, added_toast(length(added_ids)))
     |> load()}
  end

  def handle_event("archive", _params, socket) do
    Groups.destroy_group!(socket.assigns.group, actor: socket.assigns.current_user)
    {:noreply, push_navigate(socket, to: ~p"/admin/groups")}
  end

  def handle_event("unarchive", _params, socket) do
    Groups.unarchive_group!(socket.assigns.group, actor: socket.assigns.current_user)
    {:noreply, socket |> put_flash(:info, "Grupo restaurado") |> load()}
  end

  def handle_event("delete", _params, socket) do
    Groups.delete_group_permanently!(socket.assigns.group, actor: socket.assigns.current_user)
    {:noreply, push_navigate(socket, to: ~p"/admin/groups")}
  end

  defp group_dialog("archive", group) do
    %{
      title: "Archivar #{group.name}",
      body:
        "El grupo y todo su subárbol salen de las listas activas y dejan de contar en promedios. El historial permanece y puedes restaurarlo cuando quieras.",
      confirm_label: "Archivar",
      event: "archive"
    }
  end

  defp group_dialog("delete", group) do
    %{
      title: "Borrar #{group.name} definitivamente",
      body:
        "Se borran el grupo, sus miembros y su historial de asistencia. Los porcentajes históricos que lo incluían dejarán de cuadrar. No se puede deshacer.",
      confirm_label: "Borrar definitivamente",
      event: "delete",
      require: group.name
    }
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
  defp move_to_group(profile_id, group_id, actor) do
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
          %{profile_id: profile_id, group_id: group_id, role: :member},
          actor: actor
        )

      %{active: true} ->
        :ok

      m ->
        Groups.update_membership!(m, %{active: true}, actor: actor)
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

  defp blank(""), do: nil
  defp blank(v), do: v

  defp since_label(%DateTime{} = inserted_at) do
    date = DateTime.to_date(inserted_at)
    if date == SgAdmin.LocalDate.today(), do: "hoy", else: EsDate.short(date)
  end

  defp access_label(%{profile: %{user: %{id: _}}} = m) do
    case m.role do
      :leader -> "Líder de grupo"
      :sub_leader -> "Sub-líder"
      :coordinator -> "Coordinador"
      _ -> "Con acceso"
    end
  end

  defp access_label(_), do: nil

  defp role_rank(:coordinator), do: 0
  defp role_rank(:leader), do: 1
  defp role_rank(:sub_leader), do: 2
  defp role_rank(_), do: 3

  # Account status of a person in a leadership role, for the Responsables card.
  # A leader with no user can't take attendance — that's the one flagged red.
  defp responsable_status(%{profile: %{user: %{id: _}}} = m), do: {:tag, access_label(m)}
  defp responsable_status(%{role: :leader}), do: {:alert, "Sin cuenta: no puede registrar"}
  defp responsable_status(_m), do: {:tag, "Sin cuenta"}

  defp at_risk_date?(nil), do: true

  defp at_risk_date?(%Date{} = date),
    do: Date.diff(SgAdmin.LocalDate.today(), date) > 21

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:groups}
      back={~p"/admin/groups"}
      back_label="Grupos y líderes"
      page_title={@group.name}
      subtitle="Quién lo lidera y quién lo compone. El tipo decide a qué eventos responde; el grupo solo decide quién está dentro."
    >
      <:primary_action>
        <button type="submit" form="group-form" class="btn btn-primary btn-sm">Guardar grupo</button>
      </:primary_action>

      <div
        :if={@group.archived_at}
        class="mb-5 flex flex-wrap items-center justify-between gap-3 rounded-lg border border-error/40 bg-error/5 px-4 py-3 text-sm text-error"
      >
        <span>Este grupo está archivado. No aparece en listas activas ni cuenta en promedios.</span>
        <button phx-click="unarchive" class="btn btn-outline btn-xs">Restaurar</button>
      </div>

      <div class="grid grid-cols-1 gap-6 lg:grid-cols-[minmax(0,1fr)_320px]">
        <div class="min-w-0 space-y-8">
          <form id="group-form" phx-submit="save" class="grid grid-cols-1 gap-4 sm:grid-cols-2">
            <label class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                Nombre del grupo
              </span>
              <input
                name="name"
                value={@form.params["name"]}
                class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
              />
            </label>
            <label class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                Tipo de grupo
              </span>
              <select
                name="group_type_id"
                class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
              >
                <option value="">Sin tipo</option>
                <option
                  :for={type <- @type_options}
                  value={type.id}
                  selected={type.id == @group.group_type_id}
                >
                  {type.name}
                </option>
              </select>
            </label>
          </form>

          <section>
            <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Dentro de
            </h3>
            <p class="mt-1 max-w-[56ch] text-xs text-base-content/70">
              El grupo que lo contiene, no necesariamente una red: puede colgar de otro
              grupo si su tipo lo admite, o directamente de la organización.
            </p>
            <div class="mt-2 rounded-lg border border-base-300 bg-base-100 p-4">
              <div :if={!@moving?} class="flex flex-wrap items-center justify-between gap-3">
                <div class="min-w-0">
                  <div class="text-sm font-semibold">
                    {(@group.parent && @group.parent.name) || "Directamente bajo la organización"}
                  </div>
                  <div :if={@group.parent} class="mt-0.5 text-xs text-base-content/70">
                    {(@group.parent.group_type && @group.parent.group_type.name) || "Sin tipo"}
                  </div>
                </div>
                <button phx-click="toggle_move" class="btn btn-outline btn-xs">Mover</button>
              </div>

              <form
                :if={@moving?}
                phx-submit="move"
                class="flex flex-wrap items-center gap-2"
              >
                <select
                  name="parent_id"
                  class="h-9 min-w-[220px] flex-1 rounded-[7px] border border-base-300 bg-base-100 px-2 text-[13px]"
                >
                  <option value="">Directamente bajo la organización</option>
                  <option
                    :for={p <- @parent_options}
                    value={p.id}
                    selected={p.id == @group.parent_id}
                  >
                    {p.label}
                  </option>
                </select>
                <button type="submit" class="btn btn-primary btn-sm">Mover aquí</button>
                <button type="button" phx-click="toggle_move" class="btn btn-ghost btn-sm">
                  Cancelar
                </button>
              </form>
            </div>
          </section>

          <section>
            <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Responsables
            </h3>
            <p class="mt-1 max-w-[56ch] text-xs text-base-content/70">
              Un grupo puede tener varios. Los nombres de los roles los define
              <%= if @group.group_type do %>
                el tipo <strong class="text-base-content">{@group.group_type.name}</strong>
              <% else %>
                el tipo de grupo
              <% end %>; el rol se asigna en la tabla de abajo.
            </p>

            <div class="mt-2 rounded-lg border border-base-300 bg-base-100">
              <div
                :for={{role, people} <- @responsables}
                class="flex gap-4 border-b border-base-200 px-4 py-3.5"
              >
                <div class="w-[104px] flex-none pt-0.5 text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                  {role_label(@group_type_settings, role)}
                </div>
                <div class="min-w-0 flex-1 space-y-1">
                  <p :if={people == []} class="text-sm text-base-content/70">Sin asignar</p>
                  <div :for={m <- people} class="flex flex-wrap items-center gap-2">
                    <span class="text-sm font-semibold">{m.profile.name}</span>
                    <% {kind, text} = responsable_status(m) %>
                    <.admin_pill kind={kind}>{text}</.admin_pill>
                  </div>
                </div>
              </div>
              <p class="px-4 py-3 text-xs text-base-content/70">
                Lo que cada rol puede hacer en el sistema se decide en <.link
                  navigate={~p"/admin/users"}
                  class="link link-hover font-semibold"
                >
                  Usuarios y roles
                </.link>, no aquí.
              </p>
            </div>
          </section>

          <section>
            <div class="mb-3 flex flex-wrap items-end justify-between gap-3">
              <div>
                <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                  Personas del grupo
                </h3>
                <p class="mt-1 max-w-[56ch] text-xs text-base-content/70">
                  Quiénes aparecen en la lista cuando este grupo toma asistencia. Sacar a alguien no
                  borra su historial: deja de contar desde la fecha del cambio.
                </p>
              </div>
              <button phx-click="open_add_modal" class="btn btn-primary btn-sm whitespace-nowrap">
                Añadir personas
              </button>
            </div>

            <div class="overflow-x-auto rounded-lg border border-base-300 bg-base-100">
              <table class="w-full min-w-[600px] text-[13px]">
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
                    class="[&>td]:border-b [&>td]:border-base-200 [&>td]:px-3 [&>td]:py-2.5 [&>td:first-child]:pl-4 last:[&>td]:border-0"
                  >
                    <td>
                      <div class="flex flex-wrap items-center gap-2">
                        <.admin_name_link navigate={~p"/profiles/#{m.profile_id}"}>
                          <span class="font-semibold">{m.profile.name}</span>
                        </.admin_name_link>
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
                            {role_label(@group_type_settings, r)}
                          </option>
                        </select>
                      </form>
                    </td>
                    <td>
                      <.admin_pill kind={if access_label(m), do: :tag, else: :plain}>
                        {access_label(m) || "Sin acceso"}
                      </.admin_pill>
                    </td>
                    <td>
                      <% last = Map.get(@last_attendance, m.profile_id) %>
                      <.admin_pill kind={if last && !at_risk_date?(last), do: :plain, else: :alert}>
                        {(last && EsDate.short(last)) || "Nunca"}
                      </.admin_pill>
                    </td>
                    <td class="whitespace-nowrap text-right">
                      <div
                        :if={@pending_remove_id != m.id}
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
                        :if={@pending_remove_id == m.id}
                        class="flex items-center justify-end gap-2"
                      >
                        <span class="text-sm text-base-content/70">¿Sacar del grupo?</span>
                        <button phx-click="do_remove" phx-value-id={m.id} class="btn btn-error btn-xs">
                          Sí, sacar
                        </button>
                        <button phx-click="cancel_remove" class="btn btn-outline btn-xs">No</button>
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
            <p class="mt-2 text-xs text-base-content/70">
              Lo decide el tipo <strong class="text-base-content">{(@group.group_type && @group.group_type.name) || "—"}</strong>, no el grupo. Para cambiarlo hay que editar el tipo.
            </p>
            <div class="mt-3 flex flex-col gap-2">
              <div
                :for={name <- @reporting_events}
                class="rounded-[7px] border border-base-300 px-3 py-2 text-[13px] font-semibold text-base-content/70"
              >
                {name}
              </div>
              <p :if={@reporting_events == []} class="text-xs text-base-content/70">
                Este tipo no reporta ningún evento.
              </p>
            </div>
            <.link
              :if={@group.group_type_id}
              navigate={~p"/admin/group-types/#{@group.group_type_id}"}
              class="btn btn-outline btn-sm mt-3 w-full"
            >
              Editar tipo {@group.group_type && @group.group_type.name}
            </.link>
          </div>

          <div class="rounded-lg border border-base-300 bg-base-100 p-4">
            <div class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              Registro
            </div>
            <div class="mt-2 text-4xl font-extrabold tracking-tight tabular-nums">
              {@registro.weeks_with_meeting}/{@registro.window}
            </div>
            <div class="mt-0.5 text-xs text-base-content/70">
              de las últimas {@registro.window} semanas con registro
            </div>
            <div class="my-4 h-px bg-base-200"></div>
            <dl class="grid grid-cols-[auto_1fr] gap-x-4 gap-y-2 text-[13px]">
              <dt class="text-base-content/70">Personas activas</dt>
              <dd class="font-semibold">{@registro.active_people}</dd>
              <dt class="text-base-content/70">En riesgo hoy</dt>
              <dd class="font-semibold">{@registro.at_risk}</dd>
            </dl>
            <p class="mt-3 text-xs text-base-content/70">
              Los porcentajes de asistencia viven en el Panel de red, acotados a un evento.
            </p>
          </div>

          <div class="rounded-lg border border-error/40 bg-base-100 p-4">
            <div class="mb-2 text-[11px] font-semibold uppercase tracking-wide text-error">
              Zona destructiva
            </div>
            <button
              :if={!@group.archived_at}
              phx-click="dialog_open"
              phx-value-which="archive"
              class="btn btn-outline btn-sm w-full"
            >
              Archivar grupo
            </button>
            <button
              :if={permanent_delete_enabled?()}
              phx-click="dialog_open"
              phx-value-which="delete"
              class="btn btn-outline btn-error btn-sm mt-2 w-full"
            >
              Borrar definitivamente
            </button>
          </div>
        </aside>
      </div>

      <.destructive_dialog dialog={@dialog} typed={@dialog_typed} />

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
              <button
                type="button"
                phx-click="add_create_new"
                class="btn btn-outline btn-sm mt-3.5"
              >
                Crear persona nueva con ese nombre
              </button>
            </div>

            <div :if={match?({:results, _}, results)}>
              <div
                :for={r <- elem(results, 1)}
                class="border-b border-base-200 last:border-0"
              >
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
    </Layouts.admin>
    """
  end
end
