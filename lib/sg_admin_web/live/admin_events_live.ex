defmodule SgAdminWeb.AdminEventsLive do
  @moduledoc """
  Tabla de Eventos (`/admin/eventos`) — `design_handoff_admin` §3,
  PLAN.md Etapa 4. Cada porcentaje del sistema está acotado a un evento; esto
  es lo que decide qué puede medirse después.

  "Abrir" es un puente hacia el nodo del catálogo que aloja el evento
  (`AdminCatalogLive`, donde ya se puede editar/crear eventos) hasta que la
  Etapa 5 le dé su propia página de detalle con el aside "Alcance resultante".
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Event, Group}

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
    {:ok, assign(socket, page_title: "Eventos")}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    query = params["q"] || ""
    filter = if params["filtro"] == "todos", do: "todos", else: "activos"
    actor = socket.assigns.current_user

    action = if filter == "todos", do: :all_including_archived, else: :read

    events =
      Event
      |> Ash.Query.for_read(action, %{}, actor: actor)
      |> Ash.Query.load([:group, :organization, :reporting_group_type, :reporting_title])
      |> Ash.read!()
      |> Enum.filter(&matches?(&1, query))
      |> Enum.sort_by(& &1.title)

    group_counts = group_counts_by_type(actor)

    {:noreply,
     assign(socket,
       events: events,
       total: total_count(actor),
       query: query,
       filter: filter,
       group_counts: group_counts
     )}
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, push_patch(socket, to: events_path(q, socket.assigns.filter))}
  end

  def handle_event("filter", %{"filtro" => filtro}, socket) do
    {:noreply, push_patch(socket, to: events_path(socket.assigns.query, filtro))}
  end

  def handle_event("toggle_archive", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    if socket.assigns.filter == "todos" do
      event = Ash.get!(Event, id, actor: actor, action: :all_including_archived)

      if event.archived_at do
        Groups.unarchive_event!(event, actor: actor)
      else
        Groups.destroy_event!(event, actor: actor)
      end
    else
      Groups.destroy_event!(Groups.get_event!(id, actor: actor), actor: actor)
    end

    {:noreply, push_patch(socket, to: events_path(socket.assigns.query, socket.assigns.filter))}
  end

  defp events_path(query, filter) do
    params = Enum.reject([q: query, filtro: filter], fn {_, v} -> v in [nil, "", "activos"] end)
    if params == [], do: ~p"/admin/eventos", else: ~p"/admin/eventos?#{params}"
  end

  defp total_count(actor), do: Ash.count!(Event, actor: actor, action: :all_including_archived)

  defp matches?(_event, ""), do: true

  defp matches?(event, q) do
    haystack =
      [event.title, reporting_label(event), cadencia(event)]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" ")
      |> String.downcase()

    String.contains?(haystack, String.downcase(q))
  end

  defp group_counts_by_type(actor) do
    Group
    |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
    |> Ash.read!()
    |> Enum.reject(& &1.archived_at)
    |> Enum.group_by(& &1.group_type_id)
    |> Map.new(fn {type_id, groups} -> {type_id, length(groups)} end)
  end

  defp groups_reached(%{reporting_group_type_id: nil}, _counts), do: nil
  defp groups_reached(%{reporting_group_type_id: id}, counts), do: Map.get(counts, id, 0)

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

  defp open_href(%{group_id: group_id}) when not is_nil(group_id),
    do: ~p"/admin/catalog/group/#{group_id}"

  defp open_href(%{organization_id: organization_id}),
    do: ~p"/admin/catalog/organization/#{organization_id}"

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

      <.admin_toolbar
        query={@query}
        filter={@filter}
        placeholder="Buscar evento"
        count={length(@events)}
        total={@total}
      />

      <div class="mt-4 overflow-x-auto rounded-lg border border-base-300 bg-base-100">
        <table class="w-full min-w-[760px] text-[13px]">
          <thead>
            <tr class="text-[11px] font-semibold text-base-content/60 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-3 [&>th]:py-2.5 [&>th:first-child]:pl-4">
              <th class="text-left">Evento</th>
              <th class="text-left">Cadencia</th>
              <th class="text-left">Define presencia</th>
              <th class="text-left">Tipo que lo reporta</th>
              <th class="text-left">Grupos</th>
              <th class="text-left">Estado</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={event <- @events}
              class="[&>td]:border-b [&>td]:border-base-200 [&>td]:px-3 [&>td]:py-2.5 [&>td:first-child]:pl-4 last:[&>td]:border-0"
            >
              <td class="font-semibold">{event.title || reporting_label(event)}</td>
              <td class="text-base-content/70">{cadencia(event)}</td>
              <td>
                <.admin_pill kind={if event.defines_presence?, do: :tag, else: :plain}>
                  {(event.defines_presence? && "Sí") || "No"}
                </.admin_pill>
              </td>
              <td class="text-base-content/70">{reporting_label(event)}</td>
              <td class="text-base-content/70">
                {groups_reached(event, @group_counts) || "—"}
              </td>
              <td>
                <.admin_pill kind={(event.archived_at && :alert) || :plain}>
                  {(event.archived_at && "Archivado") || "Activo"}
                </.admin_pill>
              </td>
              <td>
                <.admin_row_actions
                  id={event.id}
                  open_href={open_href(event)}
                  archived?={!!event.archived_at}
                  on_toggle_archive="toggle_archive"
                  confirm={
                    if event.archived_at,
                      do: "¿Restaurar #{event.title || "este evento"}?",
                      else:
                        "¿Archivar #{event.title || "este evento"}? Sale de las listas activas y deja de contar en promedios."
                  }
                />
              </td>
            </tr>
          </tbody>
        </table>
        <p :if={@events == []} class="px-4 py-8 text-center text-sm text-base-content/60">
          Nadie coincide con esta búsqueda.
        </p>
      </div>

      <p class="mt-3 text-xs text-base-content/50">
        Un evento que no define presencia se registra igual, pero no entra en promedios ni dispara alertas.
      </p>
    </Layouts.admin>
    """
  end
end
