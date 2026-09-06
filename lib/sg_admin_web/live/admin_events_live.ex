defmodule SgAdminWeb.AdminEventsLive do
  @moduledoc """
  Tabla de Eventos (`/admin/eventos`) — `design_handoff_admin` §3,
  PLAN.md Etapa 4. Cada porcentaje del sistema está acotado a un evento; esto
  es lo que decide qué puede medirse después.

  La lista la maneja `Cinder.collection` (paginación, orden y búsqueda contra
  Postgres, con estado sincronizado en la URL vía `Cinder.UrlSync`). El eje
  Activos/Todos no es un concepto de Cinder: lo lleva el segmento propio y el
  param `?filtro=`, alternando la acción de lectura de la query.

  "Abrir" es un puente hacia el nodo del catálogo que aloja el evento
  (`AdminCatalogLive`, donde ya se puede editar/crear eventos) hasta que la
  Etapa 5 le dé su propia página de detalle con el aside "Alcance resultante".
  """
  use SgAdminWeb, :live_view
  use Cinder.UrlSync

  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.Event

  @weekday_names %{
    1 => "Lunes",
    2 => "Martes",
    3 => "Miércoles",
    4 => "Jueves",
    5 => "Viernes",
    6 => "Sábado",
    7 => "Domingo"
  }

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Eventos", segment: :activos, url_state: false)}
  end

  @impl true
  def handle_params(params, uri, socket) do
    socket = Cinder.UrlSync.handle_params(params, uri, socket)
    segment = if params["filtro"] == "todos", do: :todos, else: :activos

    {:noreply,
     assign(socket,
       segment: segment,
       collection_query: events_query(segment, socket.assigns.current_user)
     )}
  end

  defp events_query(:todos, actor),
    do: Ash.Query.for_read(Event, :all_including_archived, %{}, actor: actor)

  defp events_query(:activos, actor),
    do: Ash.Query.for_read(Event, :read, %{}, actor: actor)

  @impl true
  def handle_event("toggle_archive", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    case socket.assigns.segment do
      :todos ->
        event = Ash.get!(Event, id, actor: actor, action: :all_including_archived)

        if event.archived_at,
          do: Groups.unarchive_event!(event, actor: actor),
          else: Groups.destroy_event!(event, actor: actor)

      :activos ->
        Groups.destroy_event!(Groups.get_event!(id, actor: actor), actor: actor)
    end

    {:noreply, Cinder.Refresh.refresh_table(socket, "admin-events")}
  end

  defp reporting_label(%{reporting_group_type: %{name: name}, reporting_title: nil}), do: name

  defp reporting_label(%{
         reporting_title: %{name: name},
         reporting_title_scope_group: nil
       }),
       do: "Cargo: #{name}"

  defp reporting_label(%{
         reporting_title: %{name: name},
         reporting_title_scope_group: %{name: scope}
       }),
       do: "Cargo: #{name} (#{scope})"

  defp reporting_label(_), do: "—"

  defp cadencia(%{is_recurring?: true, weekday: weekday}),
    do: "Semanal · #{Map.get(@weekday_names, weekday, "?")}"

  defp cadencia(%{is_recurring?: false, date: date}) when not is_nil(date),
    do: "Único · #{SgAdminWeb.Helpers.EsDate.day_month(date)}"

  defp cadencia(_), do: "Sin cadencia fija"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      badges={@admin_health.badges}
      active={:events}
      page_title="Eventos"
      subtitle="Cada porcentaje del sistema está acotado a un evento. Lo que se define aquí determina qué puede medirse después."
    >
      <:primary_action>
        <.link navigate={~p"/admin/catalog"} class="btn btn-outline btn-sm">
          Crear en el catálogo
        </.link>
      </:primary_action>

      <div class="mb-4">
        <.admin_segment segment={@segment} base_path="/admin/eventos" url_state={@url_state} />
      </div>

      <Cinder.collection
        id="admin-events"
        query={@collection_query}
        actor={@current_user}
        url_state={@url_state}
        page_size={[default: 25, options: [25, 50, 100]]}
        query_opts={[
          load: [
            :reporting_group_type,
            :reporting_title,
            :reporting_title_scope_group,
            :reached_groups_count
          ]
        ]}
      >
        <:col :let={event} field="title" label="Evento" sort search class="font-semibold">
          {event.title || reporting_label(event)}
        </:col>
        <:col :let={event} label="Cadencia" class="text-base-content/70">
          {cadencia(event)}
        </:col>
        <:col
          :let={event}
          field="defines_presence?"
          label="Define presencia"
          filter={[type: :boolean, labels: %{true: "Sí", false: "No"}]}
        >
          <.admin_pill kind={if event.defines_presence?, do: :tag, else: :plain}>
            {(event.defines_presence? && "Sí") || "No"}
          </.admin_pill>
        </:col>
        <:col :let={event} label="Tipo que lo reporta" class="text-base-content/70">
          {reporting_label(event)}
        </:col>
        <:col
          :let={event}
          field="reached_groups_count"
          label="Grupos"
          sort
          class="text-base-content/70"
        >
          {event.reached_groups_count}
        </:col>
        <:col :let={event} label="Estado">
          <.admin_pill kind={(event.archived_at && :alert) || :plain}>
            {(event.archived_at && "Archivado") || "Activo"}
          </.admin_pill>
        </:col>
        <:col :let={event} label="">
          <.admin_row_actions
            id={event.id}
            open_href={~p"/admin/eventos/#{event.id}"}
            archived?={!!event.archived_at}
            on_toggle_archive="toggle_archive"
            confirm={
              if event.archived_at,
                do: "¿Restaurar #{event.title || "este evento"}?",
                else:
                  "¿Archivar #{event.title || "este evento"}? Sale de las listas activas y deja de contar en promedios."
            }
          />
        </:col>
        <:empty :let={ctx}>
          <p class="py-8 text-center text-sm text-base-content/60">
            {if ctx.filtered?,
              do: "Nadie coincide con esta búsqueda.",
              else: "Todavía no hay eventos."}
          </p>
        </:empty>
      </Cinder.collection>

      <p class="mt-3 text-xs text-base-content/50">
        Un evento que no define presencia se registra igual, pero no entra en promedios ni dispara alertas.
      </p>
    </Layouts.admin>
    """
  end
end
