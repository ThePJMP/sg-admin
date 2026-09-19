defmodule SgAdminWeb.AdminGroupsLive do
  @moduledoc """
  Tabla de Grupos y líderes (`/admin/grupos`) — `design_handoff_admin` §3,
  PLAN.md Etapa 4. Un grupo sin líder no puede registrar asistencia: aparece
  en el panel como sin datos, no como ausente (misma regla que
  `SystemHealth`'s `:groups_without_leader`).

  La lista la maneja `Cinder.collection` (estado sincronizado en la URL vía
  `Cinder.UrlSync`); el eje Activos/Todos lo lleva el segmento propio y el
  param `?filtro=`. "Red" es el ancestro raíz del grupo
  (el modelo no tiene una `Red` como recurso propio — ver README §11) y se
  resuelve recorriendo `parent_id` sobre `@groups_by_id`.

  §13 (retiro de `AdminCatalogLive`): la única capacidad de esa vista que no
  vivía ya en otro lado era navegar el árbol de subgrupos anidados. Se
  conserva aquí, dentro de esta misma tabla, con sangría por nivel en la
  columna "Grupo" y una columna "Dentro de" que nombra al padre directo
  (distinto de "Red", que es el ancestro raíz) — ambas resueltas con el
  mismo recorrido de `parent_id` sobre `@groups_by_id`.
  """
  use SgAdminWeb, :live_view
  use Cinder.UrlSync

  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Group, GroupType}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Grupos y líderes",
       segment: :activos,
       groups_by_id: %{},
       type_options: [],
       url_state: false
     )}
  end

  @impl true
  def handle_params(params, uri, socket) do
    socket = Cinder.UrlSync.handle_params(params, uri, socket)
    segment = if params["filtro"] == "todos", do: :todos, else: :activos
    actor = socket.assigns.current_user

    {:noreply,
     assign(socket,
       segment: segment,
       collection_query: groups_query(segment, actor),
       groups_by_id: groups_by_id(actor),
       type_options: type_options(actor)
     )}
  end

  defp type_options(actor) do
    GroupType
    |> Ash.Query.for_read(:read, %{}, actor: actor)
    |> Ash.Query.sort(:name)
    |> Ash.read!()
    |> Enum.map(&{&1.name, &1.name})
  end

  # Custom filter (`<:filter fn>`): fires only when the checkbox is checked.
  defp filter_no_leader(query, _config), do: Ash.Query.filter(query, leaders_count == 0)

  defp groups_query(:todos, actor),
    do: Ash.Query.for_read(Group, :all_including_archived, %{}, actor: actor)

  defp groups_query(:activos, actor),
    do: Ash.Query.for_read(Group, :read, %{}, actor: actor)

  # Whole-tree lookup for resolving "Red" — small table, one query. Includes
  # archived nodes so an active group under an archived ancestor still names
  # its network.
  defp groups_by_id(actor) do
    Group
    |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
    |> Ash.read!()
    |> Map.new(&{&1.id, &1})
  end

  @impl true
  def handle_event("toggle_archive", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    case socket.assigns.segment do
      :todos ->
        group = Ash.get!(Group, id, actor: actor, action: :all_including_archived)

        if group.archived_at,
          do: Groups.unarchive_group!(group, actor: actor),
          else: Groups.destroy_group!(group, actor: actor)

      :activos ->
        Groups.destroy_group!(Groups.get_group!(id, actor: actor), actor: actor)
    end

    {:noreply,
     socket
     |> assign(groups_by_id: groups_by_id(actor))
     |> Cinder.Refresh.refresh_table("admin-groups")}
  end

  # Walk parent_id to the topmost ancestor. A root group has no "red" of its
  # own — it *is* one.
  defp red_name(%{parent_id: nil}, _by_id), do: nil
  defp red_name(group, by_id), do: root(group, by_id, 0) |> then(&(&1 && &1.name))

  defp root(%{parent_id: nil} = group, _by_id, _hops), do: group
  defp root(group, _by_id, hops) when hops >= 10, do: group

  defp root(%{parent_id: parent_id}, by_id, hops) do
    case Map.get(by_id, parent_id) do
      nil -> nil
      parent -> root(parent, by_id, hops + 1)
    end
  end

  # Direct parent's name — "Dentro de" (§13), distinct from "Red" (the root
  # ancestor). `nil` for a root group.
  defp parent_name(%{parent_id: nil}, _by_id), do: nil

  defp parent_name(%{parent_id: parent_id}, by_id),
    do: Map.get(by_id, parent_id) |> then(&(&1 && &1.name))

  # Nesting depth for the "Grupo" column's indentation, capped like `root/3`
  # so a cyclic tree (shouldn't happen, but this reads other groups outside
  # any transaction) can't loop forever.
  defp depth(group, by_id), do: depth(group, by_id, 0)
  defp depth(%{parent_id: nil}, _by_id, hops), do: hops
  defp depth(_group, _by_id, hops) when hops >= 10, do: hops

  defp depth(%{parent_id: parent_id}, by_id, hops) do
    case Map.get(by_id, parent_id) do
      nil -> hops
      parent -> depth(parent, by_id, hops + 1)
    end
  end

  defp leader_names(%{leaders: leaders}) when is_list(leaders) and leaders != [],
    do: Enum.map_join(leaders, ", ", & &1.name)

  defp leader_names(_), do: nil

  defp type_name(%{group_type: %{name: name}}), do: name
  defp type_name(_), do: "—"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:groups}
      page_title="Grupos y líderes"
      subtitle="Un grupo sin líder no puede registrar asistencia: aparece en el panel como sin datos, no como ausente."
    >
      <:primary_action>
        <.link navigate={~p"/admin/grupos/nueva"} class="btn btn-primary btn-sm">
          Nuevo grupo
        </.link>
      </:primary_action>

      <div class="mb-4">
        <.admin_segment segment={@segment} base_path="/admin/grupos" url_state={@url_state} />
      </div>

      <Cinder.collection
        id="admin-groups"
        query={@collection_query}
        actor={@current_user}
        url_state={@url_state}
        page_size={[default: 25, options: [25, 50, 100]]}
        query_opts={[load: [:leaders, :leaders_count, :active_members_count, :group_type]]}
      >
        <:col :let={group} field="name" label="Grupo" sort search class="font-semibold">
          <span style={"padding-left: #{depth(group, @groups_by_id) * 16}px"} class="inline-block">
            {group.name}
          </span>
        </:col>
        <:col :let={group} label="Dentro de" class="text-base-content/70">
          {parent_name(group, @groups_by_id) || "—"}
        </:col>
        <:col :let={group} field="leaders.name" label="Líder" search>
          <.admin_pill kind={if leader_names(group), do: :plain, else: :alert}>
            {leader_names(group) || "Sin líder"}
          </.admin_pill>
        </:col>
        <:col
          :let={group}
          field="group_type.name"
          label="Tipo"
          class="text-base-content/70"
          filter={[type: :select, prompt: "Todos los tipos", options: @type_options]}
        >
          {type_name(group)}
        </:col>
        <:col :let={group} label="Red" class="text-base-content/70">
          {red_name(group, @groups_by_id) || "—"}
        </:col>
        <:col
          :let={group}
          field="active_members_count"
          label="Personas"
          sort
          class="text-base-content/70"
        >
          {group.active_members_count}
        </:col>
        <:col :let={group} label="Estado">
          <.admin_pill kind={(group.archived_at && :alert) || :plain}>
            {(group.archived_at && "Archivado") || "Activo"}
          </.admin_pill>
        </:col>
        <:col :let={group} label="">
          <.admin_row_actions
            id={group.id}
            open_href={~p"/admin/grupos/#{group.id}"}
            archived?={!!group.archived_at}
            on_toggle_archive="toggle_archive"
            confirm={
              if group.archived_at,
                do: "¿Restaurar #{group.name}?",
                else: "¿Archivar #{group.name} y todo su subárbol?"
            }
          />
        </:col>
        <:filter field="sin_lider" type="checkbox" label="Solo sin líder" fn={&filter_no_leader/2} />
        <:empty :let={ctx}>
          <p class="py-8 text-center text-sm text-base-content/60">
            {if ctx.filtered?,
              do: "Nadie coincide con esta búsqueda.",
              else: "Todavía no hay grupos."}
          </p>
        </:empty>
      </Cinder.collection>
    </Layouts.admin>
    """
  end
end
