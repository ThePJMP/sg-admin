defmodule SgAdminWeb.AdminGroupTypesTableLive do
  @moduledoc """
  Tabla de Tipos de grupo (`/admin/tipos`) — `design_handoff_admin` §3,
  PLAN.md Etapa 4. El tipo decide a qué eventos responde un grupo; un tipo
  sin eventos deja a sus grupos fuera de todo panel (misma regla que
  `SystemHealth`'s `:types_without_events`).

  La lista la maneja `Cinder.collection` (estado sincronizado en la URL vía
  `Cinder.UrlSync`); el eje Activos/Todos lo lleva el segmento propio y el
  param `?filtro=`.

  El nombre del tipo enlaza a su detalle (`AdminGroupTypeLive`,
  `/admin/tipos/:id`) y "Nuevo tipo" a su alta (`/admin/tipos/nueva`).
  """
  use SgAdminWeb, :live_view
  use Cinder.UrlSync

  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.GroupType

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user

    organization_id =
      case Groups.list_organizations!(actor: actor) do
        [%{id: id} | _] -> id
        _ -> nil
      end

    {:ok,
     assign(socket,
       page_title: "Tipos de grupo",
       organization_id: organization_id,
       segment: :activos,
       url_state: false
     )}
  end

  @impl true
  def handle_params(params, uri, socket) do
    socket = Cinder.UrlSync.handle_params(params, uri, socket)
    segment = if params["filtro"] == "todos", do: :todos, else: :activos

    {:noreply,
     assign(socket,
       segment: segment,
       collection_query: types_query(segment, socket.assigns.current_user)
     )}
  end

  defp types_query(:todos, actor),
    do: Ash.Query.for_read(GroupType, :all_including_archived, %{}, actor: actor)

  defp types_query(:activos, actor),
    do: Ash.Query.for_read(GroupType, :read, %{}, actor: actor)

  @impl true
  def handle_event("toggle_archive", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    case socket.assigns.segment do
      :todos ->
        type = Ash.get!(GroupType, id, actor: actor, action: :all_including_archived)

        if type.archived_at,
          do: Groups.unarchive_group_type!(type, actor: actor),
          else: Groups.destroy_group_type!(type, actor: actor)

      :activos ->
        Groups.destroy_group_type!(Groups.get_group_type!(id, actor: actor), actor: actor)
    end

    {:noreply, Cinder.Refresh.refresh_table(socket, "admin-group-types")}
  end

  defp reporting_events_label(%{reporting_events: events}) when is_list(events) do
    case events |> Enum.map(&(&1.title || "Evento")) |> Enum.sort() do
      [] -> nil
      titles -> Enum.join(titles, ", ")
    end
  end

  defp reporting_events_label(_), do: nil

  # Custom filter (`<:filter fn>`): fires only when the checkbox is checked.
  defp filter_no_events(query, _config),
    do: Ash.Query.filter(query, reporting_events_count == 0)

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
        <.link navigate={~p"/admin/tipos/nueva"} class="btn btn-primary btn-sm">
          Nuevo tipo
        </.link>
      </:primary_action>

      <div class="mb-4">
        <.admin_segment segment={@segment} base_path="/admin/tipos" url_state={@url_state} />
      </div>

      <Cinder.collection
        id="admin-group-types"
        query={@collection_query}
        actor={@current_user}
        url_state={@url_state}
        page_size={[default: 25, options: [25, 50, 100]]}
        query_opts={[
          load: [
            :groups_count,
            :reporting_events_count,
            reporting_events: Ash.Query.for_read(SgAdmin.Groups.Event, :read)
          ]
        ]}
      >
        <:col :let={type} field="name" label="Tipo" sort search class="font-semibold">
          <.admin_name_link navigate={~p"/admin/tipos/#{type.id}"}>{type.name}</.admin_name_link>
        </:col>
        <:col :let={type} label="Eventos que reporta">
          <.admin_pill kind={if reporting_events_label(type), do: :plain, else: :alert}>
            {reporting_events_label(type) || "Sin eventos asignados"}
          </.admin_pill>
        </:col>
        <:col :let={type} field="groups_count" label="Grupos" sort class="text-base-content/70">
          {type.groups_count}
        </:col>
        <:filter
          field="sin_eventos"
          type="checkbox"
          label="Solo sin eventos asignados"
          fn={&filter_no_events/2}
        />
        <:col :let={type} label="Estado">
          <.admin_pill kind={(type.archived_at && :alert) || :plain}>
            {(type.archived_at && "Archivado") || "Activo"}
          </.admin_pill>
        </:col>
        <:col :let={type} label="">
          <.admin_row_actions
            id={type.id}
            archived?={!!type.archived_at}
            on_toggle_archive="toggle_archive"
            confirm={
              if type.archived_at,
                do: "¿Restaurar #{type.name}?",
                else: "¿Archivar #{type.name}? Sus grupos salen de las listas activas."
            }
          />
        </:col>
        <:empty :let={ctx}>
          <p class="py-8 text-center text-sm text-base-content/60">
            {if ctx.filtered?,
              do: "Nadie coincide con esta búsqueda.",
              else: "Todavía no hay tipos de grupo."}
          </p>
        </:empty>
      </Cinder.collection>
    </Layouts.admin>
    """
  end
end
