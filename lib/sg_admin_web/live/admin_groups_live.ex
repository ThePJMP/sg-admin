defmodule SgAdminWeb.AdminGroupsLive do
  @moduledoc """
  Tabla de Grupos y líderes (`/admin/grupos`) — `design_handoff_admin` §3,
  PLAN.md Etapa 4. Un grupo sin líder no puede registrar asistencia: aparece
  en el panel como sin datos, no como ausente (misma regla que
  `SystemHealth`'s `:groups_without_leader`).

  §13 (retiro de `AdminCatalogLive`): la única capacidad de esa vista que no
  vivía ya en otro lado era navegar el árbol de subgrupos anidados.

  No usa `Cinder.collection`: se probó primero una tabla plana con sangría
  por profundidad, pero como el orden de filas era alfabético (no
  jerárquico), la sangría implicaba una adyacencia entre filas que no
  siempre era real — confundía en vez de aclarar. Esta vista renderiza un
  árbol de verdad (orden por jerarquía real, no alfabético global) armado en
  memoria a partir de `parent_id`, lo cual es viable porque el total de
  grupos de una organización es chico (decenas, no miles) — ver
  `visible_rows/4`. Al buscar o filtrar, se muestran también los ancestros y
  descendientes de cada coincidencia para no perder el hilo del árbol
  (`ancestor_ids/2`, `descendant_ids/2`).
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Group, GroupType}

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Grupos y líderes",
       segment: :activos,
       search: "",
       type_filter: nil,
       sin_lider: false,
       groups: [],
       type_options: []
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    segment = if params["filtro"] == "todos", do: :todos, else: :activos
    actor = socket.assigns.current_user

    {:noreply,
     assign(socket,
       segment: segment,
       groups: fetch_groups(segment, actor),
       type_options: type_options(actor)
     )}
  end

  defp type_options(actor) do
    GroupType
    |> Ash.Query.for_read(:read, %{}, actor: actor)
    |> Ash.Query.sort(:name)
    |> Ash.read!()
    |> Enum.map(& &1.name)
  end

  defp fetch_groups(segment, actor) do
    segment
    |> groups_query(actor)
    |> Ash.Query.load([:leaders, :active_members_count, :group_type])
    |> Ash.read!(actor: actor)
  end

  defp groups_query(:todos, actor),
    do: Ash.Query.for_read(Group, :all_including_archived, %{}, actor: actor)

  defp groups_query(:activos, actor),
    do: Ash.Query.for_read(Group, :read, %{}, actor: actor)

  @impl true
  def handle_event("search", %{"q" => query}, socket) do
    {:noreply, assign(socket, search: query)}
  end

  def handle_event("filter_type", %{"tipo" => tipo}, socket) do
    {:noreply, assign(socket, type_filter: if(tipo == "", do: nil, else: tipo))}
  end

  def handle_event("toggle_sin_lider", params, socket) do
    {:noreply, assign(socket, sin_lider: Map.has_key?(params, "sin_lider"))}
  end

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

    {:noreply, assign(socket, groups: fetch_groups(socket.assigns.segment, actor))}
  end

  # Flattens the forest into an ordered [{group, depth}] list: each group is
  # followed immediately by its children (sorted by name), recursively — real
  # tree order, not the alphabetical order a plain sortable table would give.
  # With no active filter every group is visible; with one, a group is
  # visible if it matches, or is an ancestor/descendant of one that does, so
  # the tree around a match stays legible instead of collapsing to orphans.
  defp visible_rows(groups, search, type_filter, sin_lider) do
    by_id = Map.new(groups, &{&1.id, &1})
    by_parent = Enum.group_by(groups, & &1.parent_id)
    search = search |> to_string() |> String.trim() |> String.downcase()
    active? = search != "" or type_filter not in [nil, ""] or sin_lider

    visible_ids =
      if active? do
        matches = Enum.filter(groups, &group_matches?(&1, search, type_filter, sin_lider))

        matches
        |> Enum.flat_map(&ancestor_ids(&1, by_id))
        |> Kernel.++(Enum.flat_map(matches, &descendant_ids(&1.id, by_parent)))
        |> Kernel.++(Enum.map(matches, & &1.id))
        |> MapSet.new()
      else
        MapSet.new(groups, & &1.id)
      end

    by_parent
    |> Map.get(nil, [])
    |> sort_siblings()
    |> flatten(by_parent, visible_ids, 0)
  end

  defp group_matches?(group, search, type_filter, sin_lider) do
    search_ok =
      search == "" or String.contains?(String.downcase(group.name), search) or
        Enum.any?(group.leaders, &String.contains?(String.downcase(&1.name), search))

    type_ok = type_filter in [nil, ""] or type_name(group) == type_filter
    lider_ok = !sin_lider or group.leaders == []

    search_ok and type_ok and lider_ok
  end

  defp sort_siblings(groups), do: Enum.sort_by(groups, &String.downcase(&1.name))

  defp flatten(groups, by_parent, visible_ids, depth) do
    groups
    |> Enum.filter(&MapSet.member?(visible_ids, &1.id))
    |> Enum.flat_map(fn group ->
      children = by_parent |> Map.get(group.id, []) |> sort_siblings()
      [{group, depth} | flatten(children, by_parent, visible_ids, depth + 1)]
    end)
  end

  @max_hops 10

  defp ancestor_ids(group, by_id), do: ancestor_ids(group, by_id, 0, [])
  defp ancestor_ids(%{parent_id: nil}, _by_id, _hops, acc), do: acc
  defp ancestor_ids(_group, _by_id, hops, acc) when hops >= @max_hops, do: acc

  defp ancestor_ids(%{parent_id: parent_id}, by_id, hops, acc) do
    case Map.get(by_id, parent_id) do
      nil -> acc
      parent -> ancestor_ids(parent, by_id, hops + 1, [parent.id | acc])
    end
  end

  defp descendant_ids(id, by_parent), do: descendant_ids([id], by_parent, @max_hops, [])
  defp descendant_ids(_frontier, _by_parent, 0, acc), do: acc
  defp descendant_ids([], _by_parent, _hops, acc), do: acc

  defp descendant_ids(frontier, by_parent, hops, acc) do
    child_ids =
      frontier
      |> Enum.flat_map(&Map.get(by_parent, &1, []))
      |> Enum.map(& &1.id)

    descendant_ids(child_ids, by_parent, hops - 1, child_ids ++ acc)
  end

  defp responsables_label(%{leaders: [first | rest]}) when rest != [],
    do: "#{first.name} +#{length(rest)}"

  defp responsables_label(%{leaders: [first]}), do: first.name
  defp responsables_label(_), do: nil

  defp personas_label(count), do: "#{count} #{if count == 1, do: "persona", else: "personas"}"

  defp type_name(%{group_type: %{name: name}}), do: name
  defp type_name(_), do: "—"

  @impl true
  def render(assigns) do
    rows = visible_rows(assigns.groups, assigns.search, assigns.type_filter, assigns.sin_lider)
    assigns = assign(assigns, rows: rows)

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

      <div class="mb-4 flex flex-wrap items-center gap-3">
        <div class="-mx-1 flex gap-0.5 overflow-x-auto rounded-[7px] border border-base-300 bg-base-200 p-0.5 lg:mx-0 lg:inline-flex">
          <.link
            :for={{key, label} <- [{:activos, "Activos"}, {:todos, "Todos"}]}
            patch={if key == :todos, do: ~p"/admin/grupos?filtro=todos", else: ~p"/admin/grupos"}
            class={[
              "whitespace-nowrap rounded-[5px] px-3 py-1.5 text-xs transition-colors lg:px-2.5 lg:py-1",
              (@segment == key && "bg-base-100 font-semibold shadow-sm") ||
                "font-medium text-base-content/60"
            ]}
          >
            {label}
          </.link>
        </div>

        <form id="admin-groups-search" phx-change="search" class="flex-1">
          <input
            type="text"
            name="q"
            value={@search}
            placeholder="Buscar grupo o líder"
            autocomplete="off"
            phx-debounce="200"
            class="h-9 w-full max-w-xs rounded-[7px] border border-base-300 bg-base-100 px-2.5 text-sm"
          />
        </form>

        <form id="admin-groups-filter-type" phx-change="filter_type">
          <select
            aria-label="Filtrar por tipo de grupo"
            name="tipo"
            class="select select-bordered select-sm"
          >
            <option value="" selected={is_nil(@type_filter)}>Todos los tipos</option>
            <option :for={name <- @type_options} value={name} selected={@type_filter == name}>
              {name}
            </option>
          </select>
        </form>

        <form
          id="admin-groups-sin-lider"
          phx-change="toggle_sin_lider"
          class="flex items-center gap-1.5 text-sm"
        >
          <input
            type="checkbox"
            name="sin_lider"
            checked={@sin_lider}
            class="checkbox checkbox-sm"
            aria-label="Solo sin líder"
          /> Solo sin líder
        </form>

        <span class="ml-auto text-sm text-base-content/60">
          {length(@rows)} {if length(@rows) == 1, do: "grupo", else: "grupos"}
        </span>
      </div>

      <div class="overflow-x-auto rounded-lg border border-base-300 bg-base-100">
        <table class="w-full min-w-[720px] text-[13px]">
          <thead>
            <tr class="text-[11px] font-semibold text-base-content/60 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-3 [&>th]:py-2.5 [&>th:first-child]:pl-4">
              <th class="text-left">Grupo</th>
              <th class="text-left">Responsables</th>
              <th class="text-left">Tipo</th>
              <th class="text-left">Personas</th>
              <th class="text-left">Estado</th>
              <th class="text-right pr-4">Acciones</th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={{group, depth} <- @rows}
              class={[
                "align-top [&>td]:border-b [&>td]:border-base-200 [&>td]:px-3 [&>td]:py-3 [&>td:first-child]:pl-4 last:[&>td]:border-0",
                depth == 0 && "bg-base-200/60"
              ]}
            >
              <td class={depth == 0 && "font-semibold"}>
                <span
                  :if={depth > 0}
                  class="inline-block border-l-2 border-base-300 pl-3"
                  style={"margin-left: #{(depth - 1) * 20}px"}
                >
                  {group.name}
                </span>
                <span :if={depth == 0}>{group.name}</span>
              </td>
              <td>
                <.admin_pill kind={if responsables_label(group), do: :plain, else: :alert}>
                  {responsables_label(group) || "Sin líder"}
                </.admin_pill>
              </td>
              <td class="text-base-content/70">{type_name(group)}</td>
              <td class="text-base-content/70">{personas_label(group.active_members_count)}</td>
              <td>
                <.admin_pill kind={(group.archived_at && :alert) || :plain}>
                  {(group.archived_at && "Archivado") || "Activo"}
                </.admin_pill>
              </td>
              <td>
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
              </td>
            </tr>
            <tr :if={@rows == []}>
              <td colspan="6" class="py-8 text-center text-sm text-base-content/60">
                {if (@search != "" or @type_filter) || @sin_lider,
                  do: "Nadie coincide con esta búsqueda.",
                  else: "Todavía no hay grupos."}
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </Layouts.admin>
    """
  end
end
