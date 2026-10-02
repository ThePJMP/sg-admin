defmodule SgAdminWeb.AdminConsolidationStagesLive do
  @moduledoc """
  Etapas de consolidación (`/admin/consolidacion`) — `design_handoff_asistencia`
  ETAPA_9.md §3/9a. Las columnas del tablero `/consolidacion`, en orden.

  Una lista ordenada, no una tabla Cinder: el orden es el dato principal
  (subir/bajar intercambia `position` con la vecina). Archivar una etapa
  la saca del tablero; quien estaba en ella la conserva en su perfil hasta
  que alguien la mueva.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user

    organization_id =
      case Groups.current_organization!(actor: actor) do
        %{id: id} -> id
        nil -> nil
      end

    {:ok,
     socket
     |> assign(
       page_title: "Etapas de consolidación",
       organization_id: organization_id,
       show_archived?: false,
       creating?: false
     )
     |> load_stages()}
  end

  @impl true
  def handle_event("toggle_new", _params, socket) do
    {:noreply, assign(socket, creating?: !socket.assigns.creating?)}
  end

  def handle_event("toggle_archived", _params, socket) do
    {:noreply,
     socket
     |> assign(show_archived?: !socket.assigns.show_archived?)
     |> load_stages()}
  end

  def handle_event("create", %{"name" => name}, socket) do
    attrs = %{name: String.trim(name), organization_id: socket.assigns.organization_id}

    case Groups.create_consolidation_stage(attrs, actor: socket.assigns.current_user) do
      {:ok, _stage} ->
        {:noreply,
         socket
         |> assign(creating?: false)
         |> put_flash(:info, "Etapa «#{attrs.name}» creada")
         |> load_stages()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Ese nombre ya existe o está vacío.")}
    end
  end

  def handle_event("rename", %{"stage_id" => id, "name" => name}, socket) do
    actor = socket.assigns.current_user
    stage = find_stage(socket, id)

    case Groups.update_consolidation_stage(stage, %{name: String.trim(name)}, actor: actor) do
      {:ok, _stage} ->
        {:noreply, load_stages(socket)}

      {:error, _} ->
        {:noreply,
         socket
         |> put_flash(:error, "Ese nombre ya existe o está vacío.")
         |> load_stages()}
    end
  end

  def handle_event("move", %{"id" => id, "dir" => dir}, socket) do
    active = Enum.reject(socket.assigns.stages, & &1.archived_at)
    index = Enum.find_index(active, &(&1.id == id))
    neighbor = if dir == "up", do: index - 1, else: index + 1

    if index && neighbor >= 0 && neighbor < length(active) do
      active
      |> List.replace_at(index, Enum.at(active, neighbor))
      |> List.replace_at(neighbor, Enum.at(active, index))
      |> renumber(socket.assigns.current_user)
    end

    {:noreply, load_stages(socket)}
  end

  def handle_event("toggle_archive", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    stage = find_stage(socket, id)

    if stage.archived_at,
      do: Groups.unarchive_consolidation_stage!(stage, actor: actor),
      else: Groups.destroy_consolidation_stage!(stage, actor: actor)

    {:noreply, load_stages(socket)}
  end

  # Rewrites `position` as the list index, touching only rows that moved.
  # Renumbering (rather than swapping two values) also heals duplicate
  # positions left by archived/restored stages.
  defp renumber(stages, actor) do
    stages
    |> Enum.with_index()
    |> Enum.each(fn {stage, position} ->
      if stage.position != position,
        do: Groups.update_consolidation_stage!(stage, %{position: position}, actor: actor)
    end)
  end

  defp find_stage(socket, id), do: Enum.find(socket.assigns.stages, &(&1.id == id))

  defp load_stages(socket) do
    actor = socket.assigns.current_user

    stages =
      if socket.assigns.show_archived?,
        do: Groups.list_all_consolidation_stages!(actor: actor, load: [:profiles_count]),
        else: Groups.list_consolidation_stages!(actor: actor, load: [:profiles_count])

    assign(socket, stages: stages)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:consolidation_stages}
      page_title="Etapas de consolidación"
      subtitle="Las columnas del tablero de consolidación, en orden. Cada persona en el embudo está en una sola etapa."
    >
      <:primary_action :if={@organization_id}>
        <button type="button" phx-click="toggle_new" class="btn btn-primary btn-sm">
          Nueva etapa
        </button>
      </:primary_action>

      <form
        :if={@creating?}
        id="new-consolidation-stage"
        phx-submit="create"
        class="mb-4 flex flex-wrap items-end gap-3 rounded-lg border border-base-300 bg-base-100 p-4"
      >
        <label class="flex flex-col gap-1.5">
          <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
            Nombre de la etapa
          </span>
          <input
            type="text"
            name="name"
            autocomplete="off"
            placeholder="p. ej. Primera visita"
            class="h-9 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
          />
        </label>
        <button type="submit" class="btn btn-primary btn-sm">Crear</button>
        <button type="button" phx-click="toggle_new" class="btn btn-ghost btn-sm">Cancelar</button>
      </form>

      <div class="mb-4 flex items-center justify-between">
        <span class="text-sm text-base-content/70">
          {length(Enum.reject(@stages, & &1.archived_at))} etapas activas
        </span>
        <label class="flex items-center gap-2 text-[13px]">
          <input
            type="checkbox"
            checked={@show_archived?}
            phx-click="toggle_archived"
            class="checkbox checkbox-sm"
          /> Mostrar archivadas
        </label>
      </div>

      <div class="rounded-lg border border-base-300 bg-base-100">
        <div
          :for={{stage, i} <- Enum.with_index(@stages)}
          id={"stage-#{stage.id}"}
          class="flex items-center gap-3 border-b border-base-200 px-4 py-2.5 last:border-0"
        >
          <span class="w-6 text-right text-xs font-semibold tabular-nums text-base-content/70">
            {if stage.archived_at, do: "—", else: i + 1}
          </span>
          <form
            id={"rename-stage-#{stage.id}"}
            phx-change="rename"
            phx-debounce="blur"
            class="min-w-0 flex-1"
          >
            <input type="hidden" name="stage_id" value={stage.id} />
            <input
              type="text"
              name="name"
              value={stage.name}
              disabled={!is_nil(stage.archived_at)}
              class="h-8 w-full rounded-[7px] border border-transparent bg-transparent px-2 text-sm font-semibold hover:border-base-300 focus:border-[#bab6b6]"
            />
          </form>
          <span class="whitespace-nowrap text-xs text-base-content/70">
            {stage.profiles_count} {(stage.profiles_count == 1 && "persona") || "personas"}
          </span>
          <.admin_pill :if={stage.archived_at} kind={:alert}>Archivada</.admin_pill>
          <div :if={!stage.archived_at} class="flex gap-0.5">
            <button
              type="button"
              phx-click="move"
              phx-value-id={stage.id}
              phx-value-dir="up"
              aria-label="Subir"
              class="btn btn-ghost btn-xs"
            >
              <.icon name="hero-chevron-up" class="size-4" />
            </button>
            <button
              type="button"
              phx-click="move"
              phx-value-id={stage.id}
              phx-value-dir="down"
              aria-label="Bajar"
              class="btn btn-ghost btn-xs"
            >
              <.icon name="hero-chevron-down" class="size-4" />
            </button>
          </div>
          <button
            type="button"
            phx-click="toggle_archive"
            phx-value-id={stage.id}
            data-confirm={
              if stage.archived_at,
                do: "¿Restaurar «#{stage.name}»?",
                else:
                  "¿Archivar «#{stage.name}»? Sale del tablero; quien esté en ella la conserva en su perfil hasta que alguien la mueva."
            }
            class={[
              "link link-hover text-sm",
              (stage.archived_at && "text-primary") || "text-base-content/70"
            ]}
          >
            {(stage.archived_at && "Restaurar") || "Archivar"}
          </button>
        </div>
        <p :if={@stages == []} class="py-8 text-center text-sm text-base-content/70">
          Todavía no hay etapas. Crea la primera para empezar a usar el tablero de consolidación.
        </p>
      </div>
    </Layouts.admin>
    """
  end
end
