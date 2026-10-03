defmodule SgAdminWeb.AdminAbsenceReasonsLive do
  @moduledoc """
  Tabla de Motivos de ausencia (`/admin/absence-reasons`) — `design_handoff_admin`
  §3, PLAN.md Etapa 8. El motivo que elige el líder al marcar una falta.
  Solo los que **cortan la racha** interrumpen una racha de ausencias
  seguidas (lo lee `SgAdmin.Groups.AttendanceAlerts` por fila).

  Archivar un motivo lo saca del bottom sheet de captura; las asistencias
  históricas que lo usan lo siguen mostrando. "Usos este mes" cuenta las
  asistencias marcadas con ese motivo dentro del mes en curso.
  """
  use SgAdminWeb, :live_view
  use Cinder.UrlSync

  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.AbsenceReason

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user

    organization_id =
      case Groups.current_organization!(actor: actor) do
        %{id: id} -> id
        nil -> nil
      end

    {:ok,
     assign(socket,
       page_title: "Motivos de ausencia",
       organization_id: organization_id,
       segment: :activos,
       url_state: false,
       creating?: false
     )}
  end

  @impl true
  def handle_params(params, uri, socket) do
    socket = Cinder.UrlSync.handle_params(params, uri, socket)
    segment = if params["filtro"] == "todos", do: :todos, else: :activos

    {:noreply,
     assign(socket,
       segment: segment,
       collection_query: reasons_query(segment, socket.assigns.current_user)
     )}
  end

  defp reasons_query(:todos, actor),
    do: Ash.Query.for_read(AbsenceReason, :all_including_archived, %{}, actor: actor)

  defp reasons_query(:activos, actor),
    do: Ash.Query.for_read(AbsenceReason, :read, %{}, actor: actor)

  @impl true
  def handle_event("toggle_new", _params, socket) do
    {:noreply, assign(socket, creating?: !socket.assigns.creating?)}
  end

  def handle_event("create", %{"name" => name} = params, socket) do
    actor = socket.assigns.current_user

    attrs = %{
      name: String.trim(name),
      breaks_streak?: params["breaks_streak"] == "on",
      organization_id: socket.assigns.organization_id
    }

    case Groups.create_absence_reason(attrs, actor: actor) do
      {:ok, _reason} ->
        {:noreply,
         socket
         |> assign(creating?: false)
         |> put_flash(:info, "Motivo «#{attrs.name}» creado")
         |> refresh()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Ese nombre ya existe o está vacío.")}
    end
  end

  def handle_event("toggle_streak", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    reason = Groups.get_absence_reason!(id, actor: actor)
    Groups.update_absence_reason!(reason, %{breaks_streak?: !reason.breaks_streak?}, actor: actor)
    {:noreply, refresh(socket)}
  end

  def handle_event("toggle_archive", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    case socket.assigns.segment do
      :todos ->
        reason = Ash.get!(AbsenceReason, id, actor: actor, action: :all_including_archived)

        if reason.archived_at,
          do: Groups.unarchive_absence_reason!(reason, actor: actor),
          else: Groups.destroy_absence_reason!(reason, actor: actor)

      :activos ->
        Groups.destroy_absence_reason!(Groups.get_absence_reason!(id, actor: actor), actor: actor)
    end

    {:noreply, refresh(socket)}
  end

  defp refresh(socket), do: Cinder.Refresh.refresh_table(socket, "admin-absence-reasons")

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:absence_reasons}
      page_title="Motivos de ausencia"
      subtitle="El motivo que elige el líder al marcar una falta. Solo los que cortan la racha interrumpen una racha de ausencias seguidas."
    >
      <:primary_action :if={@organization_id}>
        <button type="button" phx-click="toggle_new" class="btn btn-primary btn-sm">
          Nuevo motivo
        </button>
      </:primary_action>

      <form
        :if={@creating?}
        phx-submit="create"
        class="mb-4 flex flex-wrap items-end gap-3 rounded-lg border border-base-300 bg-base-100 p-4"
      >
        <label class="flex flex-col gap-1.5">
          <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
            Nombre del motivo
          </span>
          <input
            type="text"
            name="name"
            autocomplete="off"
            placeholder="p. ej. Cuarentena"
            class="h-9 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
          />
        </label>
        <label class="flex items-center gap-2 pb-2 text-[13px]">
          <input type="checkbox" name="breaks_streak" checked class="checkbox checkbox-sm" />
          Corta la racha
        </label>
        <button type="submit" class="btn btn-primary btn-sm">Crear</button>
        <button type="button" phx-click="toggle_new" class="btn btn-ghost btn-sm">Cancelar</button>
      </form>

      <div class="mb-4">
        <.admin_segment segment={@segment} base_path="/admin/absence-reasons" url_state={@url_state} />
      </div>

      <Cinder.collection
        id="admin-absence-reasons"
        query={@collection_query}
        actor={@current_user}
        url_state={@url_state}
        page_size={[default: 25, options: [25, 50, 100]]}
        query_opts={[load: [:uses_this_month]]}
      >
        <:col :let={reason} field="name" label="Motivo" sort search class="font-semibold">
          {reason.name}
        </:col>
        <:col :let={reason} label="Efecto sobre la racha">
          <button
            type="button"
            phx-click="toggle_streak"
            phx-value-id={reason.id}
            title="Cambiar"
            class="inline-flex min-h-6 cursor-pointer items-center"
          >
            <.admin_pill kind={if reason.breaks_streak?, do: :tag, else: :plain}>
              {if reason.breaks_streak?, do: "Corta la racha", else: "No corta la racha"}
            </.admin_pill>
          </button>
        </:col>
        <:col
          :let={reason}
          field="uses_this_month"
          label="Usos este mes"
          sort
          class="text-base-content/70"
        >
          {reason.uses_this_month}
        </:col>
        <:col :let={reason} label="Estado">
          <.admin_pill kind={(reason.archived_at && :alert) || :plain}>
            {(reason.archived_at && "Archivado") || "Activo"}
          </.admin_pill>
        </:col>
        <:col :let={reason} label="">
          <div class="flex items-center justify-end whitespace-nowrap">
            <button
              type="button"
              phx-click="toggle_archive"
              phx-value-id={reason.id}
              data-confirm={
                if reason.archived_at,
                  do: "¿Restaurar «#{reason.name}»?",
                  else:
                    "¿Archivar «#{reason.name}»? Sale del bottom sheet de captura; las asistencias que ya lo usan lo siguen mostrando."
              }
              class={[
                "link link-hover text-sm",
                (reason.archived_at && "text-primary") || "text-base-content/70"
              ]}
            >
              {(reason.archived_at && "Restaurar") || "Archivar"}
            </button>
          </div>
        </:col>
        <:empty :let={ctx}>
          <p class="py-8 text-center text-sm text-base-content/70">
            {if ctx.filtered?,
              do: "Ningún motivo coincide.",
              else: "Todavía no hay motivos de ausencia."}
          </p>
        </:empty>
      </Cinder.collection>

      <p class="mt-3 text-xs text-base-content/70">
        Un motivo que <span class="font-semibold">no corta la racha</span>
        deja la falta como justificada pero sigue sumando a las alertas de ausencias seguidas.
      </p>
    </Layouts.admin>
    """
  end
end
