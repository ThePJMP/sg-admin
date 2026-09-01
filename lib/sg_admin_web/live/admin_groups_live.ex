defmodule SgAdminWeb.AdminGroupsLive do
  @moduledoc """
  Tabla de Grupos y líderes (`/admin/grupos`) — `design_handoff_admin` §3,
  PLAN.md Etapa 4. Un grupo sin líder no puede registrar asistencia: aparece
  en el panel como sin datos, no como ausente (misma regla que
  `SystemHealth`'s `:groups_without_leader`).

  "Red" es el ancestro raíz del grupo (el modelo no tiene una `Red` como
  recurso propio — ver README §11, "hoy la red es un campo del grupo").
  "Abrir" navega al nodo del grupo en `AdminCatalogLive`, donde ya se
  administra: nombre, tipo, eventos y miembros.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Group, GroupType, Membership}

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Grupos y líderes")}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    query = params["q"] || ""
    filter = if params["filtro"] == "todos", do: "todos", else: "activos"
    actor = socket.assigns.current_user

    action = if filter == "todos", do: :all_including_archived, else: :read

    all_groups_by_id = all_groups_by_id(actor)
    type_names = type_names(actor)
    member_counts = member_counts(actor)

    groups =
      Group
      |> Ash.Query.for_read(action, %{}, actor: actor)
      |> Ash.Query.load(:leaders)
      |> Ash.read!()
      |> Enum.filter(&matches?(&1, query))
      |> Enum.sort_by(& &1.name)

    {:noreply,
     assign(socket,
       groups: groups,
       total: total_count(actor),
       query: query,
       filter: filter,
       all_groups_by_id: all_groups_by_id,
       type_names: type_names,
       member_counts: member_counts
     )}
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, push_patch(socket, to: groups_path(q, socket.assigns.filter))}
  end

  def handle_event("filter", %{"filtro" => filtro}, socket) do
    {:noreply, push_patch(socket, to: groups_path(socket.assigns.query, filtro))}
  end

  def handle_event("toggle_archive", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    if socket.assigns.filter == "todos" do
      group = Ash.get!(Group, id, actor: actor, action: :all_including_archived)

      if group.archived_at do
        Groups.unarchive_group!(group, actor: actor)
      else
        Groups.destroy_group!(group, actor: actor)
      end
    else
      Groups.destroy_group!(Groups.get_group!(id, actor: actor), actor: actor)
    end

    {:noreply, push_patch(socket, to: groups_path(socket.assigns.query, socket.assigns.filter))}
  end

  defp groups_path(query, filter) do
    params = Enum.reject([q: query, filtro: filter], fn {_, v} -> v in [nil, "", "activos"] end)
    if params == [], do: ~p"/admin/grupos", else: ~p"/admin/grupos?#{params}"
  end

  defp total_count(actor), do: Ash.count!(Group, actor: actor, action: :all_including_archived)

  defp matches?(_group, ""), do: true

  defp matches?(group, q) do
    leader_names = group.leaders |> Enum.map_join(" ", & &1.name)
    haystack = String.downcase("#{group.name} #{leader_names}")
    String.contains?(haystack, String.downcase(q))
  end

  defp all_groups_by_id(actor) do
    Group
    |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
    |> Ash.read!()
    |> Map.new(&{&1.id, &1})
  end

  defp type_names(actor) do
    GroupType
    |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
    |> Ash.read!()
    |> Map.new(&{&1.id, &1.name})
  end

  defp member_counts(actor) do
    Membership
    |> Ash.Query.filter(active == true and approval_status == :approved)
    |> Ash.read!(actor: actor, authorize?: false)
    |> Enum.group_by(& &1.group_id)
    |> Map.new(fn {group_id, memberships} -> {group_id, length(memberships)} end)
  end

  # Walks parent_id to the topmost ancestor. A root group (no parent) has no
  # "red" of its own — it *is* one.
  defp red_name(%{parent_id: nil}, _by_id), do: nil

  defp red_name(group, by_id), do: root(group, by_id).name

  defp root(%{parent_id: nil} = group, _by_id), do: group

  defp root(%{parent_id: parent_id}, by_id) do
    case Map.get(by_id, parent_id) do
      nil -> nil
      parent -> root(parent, by_id)
    end
  end

  defp leader_names([]), do: nil
  defp leader_names(leaders), do: Enum.map_join(leaders, ", ", & &1.name)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      badges={@admin_health.badges}
      active={:groups}
      page_title="Grupos y líderes"
      subtitle="Un grupo sin líder no puede registrar asistencia: aparece en el panel como sin datos, no como ausente."
    >
      <:primary_action>
        <.link navigate={~p"/admin/catalog"} class="btn btn-outline btn-sm">
          Crear en el catálogo
        </.link>
      </:primary_action>

      <.admin_toolbar
        query={@query}
        filter={@filter}
        placeholder="Buscar grupo o líder"
        count={length(@groups)}
        total={@total}
      />

      <div class="mt-4 overflow-x-auto rounded-lg border border-base-300 bg-base-100">
        <table class="w-full min-w-[720px] text-[13px]">
          <thead>
            <tr class="text-[11px] font-semibold text-base-content/60 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-3 [&>th]:py-2.5 [&>th:first-child]:pl-4">
              <th class="text-left">Grupo</th>
              <th class="text-left">Líder</th>
              <th class="text-left">Tipo</th>
              <th class="text-left">Red</th>
              <th class="text-left">Personas</th>
              <th class="text-left">Estado</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={group <- @groups}
              class="[&>td]:border-b [&>td]:border-base-200 [&>td]:px-3 [&>td]:py-2.5 [&>td:first-child]:pl-4 last:[&>td]:border-0"
            >
              <td class="font-semibold">{group.name}</td>
              <td>
                <.admin_pill kind={if leader_names(group.leaders), do: :plain, else: :alert}>
                  {leader_names(group.leaders) || "Sin líder"}
                </.admin_pill>
              </td>
              <td class="text-base-content/70">
                {Map.get(@type_names, group.group_type_id) || "—"}
              </td>
              <td class="text-base-content/70">{red_name(group, @all_groups_by_id) || "—"}</td>
              <td class="text-base-content/70">{Map.get(@member_counts, group.id, 0)}</td>
              <td>
                <.admin_pill kind={(group.archived_at && :alert) || :plain}>
                  {(group.archived_at && "Archivado") || "Activo"}
                </.admin_pill>
              </td>
              <td>
                <.admin_row_actions
                  id={group.id}
                  open_href={~p"/admin/catalog/group/#{group.id}"}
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
          </tbody>
        </table>
        <p :if={@groups == []} class="px-4 py-8 text-center text-sm text-base-content/60">
          Nadie coincide con esta búsqueda.
        </p>
      </div>
    </Layouts.admin>
    """
  end
end
