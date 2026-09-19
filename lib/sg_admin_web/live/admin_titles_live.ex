defmodule SgAdminWeb.AdminTitlesLive do
  @moduledoc """
  Tabla de Cargos (`/admin/cargos`), `design_handoff_admin` §12. Un `Title`
  es un cargo transversal de la iglesia (Anciano, Diácono, Tesorero),
  independiente del rol dentro de un grupo — lo lleva `ProfileTitle`, que
  registra a quién y en qué alcance (organización o un grupo específico).

  Misma armazón que las otras tablas del panel: `Cinder.collection` con
  segmento Activos/Todos propio. "Nuevo cargo" y el nombre de cada fila
  apuntan a `AdminTitleLive` (`/admin/cargos/nuevo` y `/admin/cargos/:id`),
  donde vive el otorgar/revocar y la zona destructiva.

  Reemplaza la vista huérfana que solo se alcanzaba desde el ahora retirado
  `AdminCatalogLive` (§13): ahora tiene su propio lugar en el nav
  (Estructura, junto a Grupos y líderes).
  """
  use SgAdminWeb, :live_view
  use Cinder.UrlSync

  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.Title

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
       page_title: "Cargos",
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
       collection_query: titles_query(segment, socket.assigns.current_user)
     )}
  end

  defp titles_query(:todos, actor),
    do: Ash.Query.for_read(Title, :all_including_archived, %{}, actor: actor)

  defp titles_query(:activos, actor),
    do: Ash.Query.for_read(Title, :read, %{}, actor: actor)

  @impl true
  def handle_event("toggle_archive", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    case socket.assigns.segment do
      :todos ->
        title = Ash.get!(Title, id, actor: actor, action: :all_including_archived)

        if title.archived_at,
          do: Groups.unarchive_title!(title, actor: actor),
          else: Groups.destroy_title!(title, actor: actor)

      :activos ->
        Groups.destroy_title!(Groups.get_title!(id, actor: actor), actor: actor)
    end

    {:noreply, Cinder.Refresh.refresh_table(socket, "admin-titles")}
  end

  defp holders_label(%{profile_titles: grants}) when is_list(grants) do
    case grants |> Enum.map(& &1.profile.name) |> Enum.sort() do
      [] -> nil
      names -> Enum.join(names, ", ")
    end
  end

  defp holders_label(_), do: nil

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:titles}
      page_title="Cargos"
      subtitle="Cargos transversales de la iglesia (Anciano, Diácono, Tesorero), independientes del rol dentro de un grupo."
    >
      <:primary_action :if={@organization_id}>
        <.link navigate={~p"/admin/cargos/nuevo"} class="btn btn-primary btn-sm">
          Nuevo cargo
        </.link>
      </:primary_action>

      <div class="mb-4">
        <.admin_segment segment={@segment} base_path="/admin/cargos" url_state={@url_state} />
      </div>

      <Cinder.collection
        id="admin-titles"
        query={@collection_query}
        actor={@current_user}
        url_state={@url_state}
        page_size={[default: 25, options: [25, 50, 100]]}
        query_opts={[load: [profile_titles: [:profile]]]}
      >
        <:col :let={title} field="name" label="Cargo" sort search class="font-semibold">
          {title.name}
        </:col>
        <:col :let={title} label="Personas con este cargo">
          <.admin_pill kind={if holders_label(title), do: :plain, else: :alert}>
            {holders_label(title) || "Nadie"}
          </.admin_pill>
        </:col>
        <:col :let={title} label="Estado">
          <.admin_pill kind={(title.archived_at && :alert) || :plain}>
            {(title.archived_at && "Archivado") || "Activo"}
          </.admin_pill>
        </:col>
        <:col :let={title} label="">
          <.admin_row_actions
            id={title.id}
            open_href={~p"/admin/cargos/#{title.id}"}
            archived?={!!title.archived_at}
            on_toggle_archive="toggle_archive"
            confirm={
              if title.archived_at,
                do: "¿Restaurar #{title.name}?",
                else: "¿Archivar #{title.name}?"
            }
          />
        </:col>
        <:empty :let={ctx}>
          <p class="py-8 text-center text-sm text-base-content/60">
            {if ctx.filtered?,
              do: "Nadie coincide con esta búsqueda.",
              else: "Todavía no hay cargos."}
          </p>
        </:empty>
      </Cinder.collection>
    </Layouts.admin>
    """
  end
end
