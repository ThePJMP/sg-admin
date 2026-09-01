defmodule SgAdminWeb.AdminGroupTypesTableLive do
  @moduledoc """
  Tabla de Tipos de grupo (`/admin/tipos`) — `design_handoff_admin` §3,
  PLAN.md Etapa 4. El tipo decide a qué eventos responde un grupo; un tipo
  sin eventos deja a sus grupos fuera de todo panel (misma regla que
  `SystemHealth`'s `:types_without_events`).

  "Abrir" es un puente a `AdminGroupTypesLive` (nesting/roles por
  organización), la pantalla que ya existe para editar tipos.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Event, Group, GroupType}

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user

    organization_id =
      case Groups.list_organizations!(actor: actor) do
        [%{id: id} | _] -> id
        _ -> nil
      end

    {:ok, assign(socket, page_title: "Tipos de grupo", organization_id: organization_id)}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    query = params["q"] || ""
    filter = if params["filtro"] == "todos", do: "todos", else: "activos"
    actor = socket.assigns.current_user

    action = if filter == "todos", do: :all_including_archived, else: :read

    reporting_by_type = reporting_events_by_type(actor)
    group_counts = group_counts_by_type(actor)

    types =
      GroupType
      |> Ash.Query.for_read(action, %{}, actor: actor)
      |> Ash.read!()
      |> Enum.filter(&matches?(&1, query))
      |> Enum.sort_by(& &1.name)

    {:noreply,
     assign(socket,
       types: types,
       total: total_count(actor),
       query: query,
       filter: filter,
       reporting_by_type: reporting_by_type,
       group_counts: group_counts
     )}
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, push_patch(socket, to: types_path(q, socket.assigns.filter))}
  end

  def handle_event("filter", %{"filtro" => filtro}, socket) do
    {:noreply, push_patch(socket, to: types_path(socket.assigns.query, filtro))}
  end

  def handle_event("toggle_archive", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    if socket.assigns.filter == "todos" do
      type = Ash.get!(GroupType, id, actor: actor, action: :all_including_archived)

      if type.archived_at do
        Groups.unarchive_group_type!(type, actor: actor)
      else
        Groups.destroy_group_type!(type, actor: actor)
      end
    else
      Groups.destroy_group_type!(Groups.get_group_type!(id, actor: actor), actor: actor)
    end

    {:noreply, push_patch(socket, to: types_path(socket.assigns.query, socket.assigns.filter))}
  end

  defp types_path(query, filter) do
    params = Enum.reject([q: query, filtro: filter], fn {_, v} -> v in [nil, "", "activos"] end)
    if params == [], do: ~p"/admin/tipos", else: ~p"/admin/tipos?#{params}"
  end

  defp total_count(actor),
    do: Ash.count!(GroupType, actor: actor, action: :all_including_archived)

  defp matches?(_type, ""), do: true

  defp matches?(type, q), do: String.contains?(String.downcase(type.name), String.downcase(q))

  defp reporting_events_by_type(actor) do
    Event
    |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
    |> Ash.read!()
    |> Enum.reject(& &1.archived_at)
    |> Enum.reject(&is_nil(&1.reporting_group_type_id))
    |> Enum.group_by(& &1.reporting_group_type_id, & &1.title)
  end

  defp group_counts_by_type(actor) do
    Group
    |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
    |> Ash.read!()
    |> Enum.reject(& &1.archived_at)
    |> Enum.group_by(& &1.group_type_id)
    |> Map.new(fn {type_id, groups} -> {type_id, length(groups)} end)
  end

  defp reporting_events_label(type_id, reporting_by_type) do
    case Map.get(reporting_by_type, type_id, []) do
      [] -> nil
      titles -> titles |> Enum.map(&(&1 || "Evento")) |> Enum.join(", ")
    end
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      badges={@admin_health.badges}
      active={:group_types}
      page_title="Tipos de grupo"
      subtitle="El tipo decide a qué eventos responde un grupo. Un tipo sin eventos deja a sus grupos fuera de todo panel."
    >
      <:primary_action :if={@organization_id}>
        <.link navigate={~p"/admin/group-types/#{@organization_id}"} class="btn btn-primary btn-sm">
          Nuevo tipo
        </.link>
      </:primary_action>

      <.admin_toolbar
        query={@query}
        filter={@filter}
        placeholder="Buscar tipo"
        count={length(@types)}
        total={@total}
      />

      <div class="mt-4 overflow-x-auto rounded-lg border border-base-300 bg-base-100">
        <table class="w-full min-w-[560px] text-[13px]">
          <thead>
            <tr class="text-[11px] font-semibold text-base-content/60 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-3 [&>th]:py-2.5 [&>th:first-child]:pl-4">
              <th class="text-left">Tipo</th>
              <th class="text-left">Eventos que reporta</th>
              <th class="text-left">Grupos</th>
              <th class="text-left">Estado</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={type <- @types}
              class="[&>td]:border-b [&>td]:border-base-200 [&>td]:px-3 [&>td]:py-2.5 [&>td:first-child]:pl-4 last:[&>td]:border-0"
            >
              <td class="font-semibold">{type.name}</td>
              <td>
                <.admin_pill kind={
                  if reporting_events_label(type.id, @reporting_by_type), do: :plain, else: :alert
                }>
                  {reporting_events_label(type.id, @reporting_by_type) || "Sin eventos asignados"}
                </.admin_pill>
              </td>
              <td class="text-base-content/70">{Map.get(@group_counts, type.id, 0)}</td>
              <td>
                <.admin_pill kind={(type.archived_at && :alert) || :plain}>
                  {(type.archived_at && "Archivado") || "Activo"}
                </.admin_pill>
              </td>
              <td>
                <.admin_row_actions
                  id={type.id}
                  open_href={~p"/admin/group-types/#{type.organization_id}"}
                  archived?={!!type.archived_at}
                  on_toggle_archive="toggle_archive"
                  confirm={
                    if type.archived_at,
                      do: "¿Restaurar #{type.name}?",
                      else: "¿Archivar #{type.name}? Sus grupos salen de las listas activas."
                  }
                />
              </td>
            </tr>
          </tbody>
        </table>
        <p :if={@types == []} class="px-4 py-8 text-center text-sm text-base-content/60">
          Nadie coincide con esta búsqueda.
        </p>
      </div>
    </Layouts.admin>
    """
  end
end
