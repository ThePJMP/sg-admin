defmodule SgAdminWeb.AdminConsolidationStagesLive do
  @moduledoc """
  Rutas de seguimiento (`/admin/consolidacion`) — ETAPA_9.md §3/9a y
  ETAPA_10.md §6d. Un selector de ruta (`FollowUpTrack`) y, de la elegida:
  sus etapas (las columnas del tablero `/consolidacion`, en orden), sus
  motivos de cierre (con la bandeja `outcome` para métricas) y su equipo
  (coordinación y captura).

  Listas ordenadas, no tablas Cinder: el orden es el dato principal
  (subir/bajar renumera `position`). Archivar una etapa la saca del
  tablero; los casos que estaban en ella la conservan hasta que alguien
  los mueva.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.{Accounts, Groups}

  @outcomes [{:success, "Éxito"}, {:lost, "Perdido"}, {:other, "Otro"}]
  @roles [{:coordinator, "Coordinación"}, {:capture, "Captura"}]

  @criterion_kinds [
    {:manual_check, "Casilla manual (sí / no)"},
    {:manual_count, "Contador manual con meta"},
    {:attendance, "Asistencia a eventos"},
    {:activity_count, "Contactos registrados"},
    {:membership, "Pertenece a un tipo de grupo"},
    {:time_elapsed, "Tiempo transcurrido"}
  ]
  @activity_kinds [
    {"visit", "Visita"},
    {"call", "Llamada"},
    {"message", "Mensaje"},
    {"note", "Nota"}
  ]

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
       page_title: "Rutas de seguimiento",
       organization_id: organization_id,
       show_archived?: false,
       creating?: false,
       creating_track?: false,
       profiles: Accounts.list_profiles!(actor: actor, query: [sort: [name: :asc]]),
       outcomes: @outcomes,
       criterion_kinds: @criterion_kinds,
       activity_kinds: @activity_kinds,
       criterion_kind: :manual_check,
       events: Groups.list_events!(actor: actor),
       group_types: Groups.list_group_types!(actor: actor),
       roles: @roles
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    tracks = Groups.list_follow_up_tracks!(actor: socket.assigns.current_user)
    track = Enum.find(tracks, &(&1.id == params["ruta"])) || List.first(tracks)
    {:noreply, socket |> assign(tracks: tracks, track: track) |> load_track()}
  end

  @impl true
  def handle_event("select_track", %{"ruta" => id}, socket) do
    {:noreply, push_patch(socket, to: ~p"/admin/consolidacion?ruta=#{id}")}
  end

  def handle_event("toggle_new_track", _params, socket) do
    {:noreply, assign(socket, creating_track?: !socket.assigns.creating_track?)}
  end

  def handle_event("create_track", %{"name" => name}, socket) do
    attrs = %{name: String.trim(name), organization_id: socket.assigns.organization_id}

    case Groups.create_follow_up_track(attrs, actor: socket.assigns.current_user) do
      {:ok, track} ->
        {:noreply,
         socket
         |> assign(creating_track?: false)
         |> put_flash(:info, "Ruta «#{attrs.name}» creada")
         |> push_patch(to: ~p"/admin/consolidacion?ruta=#{track.id}")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Ese nombre ya existe o está vacío.")}
    end
  end

  def handle_event("rename_track", %{"name" => name}, socket) do
    actor = socket.assigns.current_user

    case Groups.update_follow_up_track(socket.assigns.track, %{name: String.trim(name)},
           actor: actor
         ) do
      {:ok, _track} ->
        {:noreply, reload_tracks(socket)}

      {:error, _} ->
        {:noreply,
         socket
         |> put_flash(:error, "Ese nombre ya existe o está vacío.")
         |> reload_tracks()}
    end
  end

  def handle_event("toggle_public_signup", _params, socket) do
    actor = socket.assigns.current_user
    track = socket.assigns.track

    if track.public_signup_default?,
      do: Groups.clear_public_signup_default!(track, actor: actor),
      else: Groups.set_public_signup_default!(track, actor: actor)

    {:noreply, reload_tracks(socket)}
  end

  def handle_event("archive_track", _params, socket) do
    Groups.destroy_follow_up_track!(socket.assigns.track, actor: socket.assigns.current_user)
    {:noreply, push_patch(socket, to: ~p"/admin/consolidacion")}
  end

  def handle_event("toggle_new", _params, socket) do
    {:noreply, assign(socket, creating?: !socket.assigns.creating?)}
  end

  def handle_event("toggle_archived", _params, socket) do
    {:noreply,
     socket
     |> assign(show_archived?: !socket.assigns.show_archived?)
     |> load_track()}
  end

  def handle_event("create", %{"name" => name}, socket) do
    attrs = %{name: String.trim(name), track_id: socket.assigns.track.id}

    case Groups.create_consolidation_stage(attrs, actor: socket.assigns.current_user) do
      {:ok, _stage} ->
        {:noreply,
         socket
         |> assign(creating?: false)
         |> put_flash(:info, "Etapa «#{attrs.name}» creada")
         |> load_track()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Ese nombre ya existe o está vacío.")}
    end
  end

  def handle_event("rename", %{"stage_id" => id, "name" => name}, socket) do
    actor = socket.assigns.current_user
    stage = find_stage(socket, id)

    case Groups.update_consolidation_stage(stage, %{name: String.trim(name)}, actor: actor) do
      {:ok, _stage} ->
        {:noreply, load_track(socket)}

      {:error, _} ->
        {:noreply,
         socket
         |> put_flash(:error, "Ese nombre ya existe o está vacío.")
         |> load_track()}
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

    {:noreply, load_track(socket)}
  end

  def handle_event("toggle_archive", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    stage = find_stage(socket, id)

    if stage.archived_at,
      do: Groups.unarchive_consolidation_stage!(stage, actor: actor),
      else: Groups.destroy_consolidation_stage!(stage, actor: actor)

    {:noreply, load_track(socket)}
  end

  def handle_event("create_reason", %{"name" => name, "outcome" => outcome}, socket) do
    attrs = %{
      name: String.trim(name),
      outcome: String.to_existing_atom(outcome),
      track_id: socket.assigns.track.id
    }

    case Groups.create_closure_reason(attrs, actor: socket.assigns.current_user) do
      {:ok, _reason} -> {:noreply, load_track(socket)}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Ese motivo ya existe o está vacío.")}
    end
  end

  def handle_event("archive_reason", %{"id" => id}, socket) do
    reason = Enum.find(socket.assigns.reasons, &(&1.id == id))
    Groups.destroy_closure_reason!(reason, actor: socket.assigns.current_user)
    {:noreply, load_track(socket)}
  end

  def handle_event("criterion_kind", %{"kind" => kind}, socket) do
    {:noreply, assign(socket, criterion_kind: String.to_existing_atom(kind))}
  end

  def handle_event("create_criterion", %{"kind" => kind, "label" => label} = form, socket) do
    attrs = %{
      track_id: socket.assigns.track.id,
      kind: String.to_existing_atom(kind),
      label: String.trim(label),
      required?: form["required?"] in ["true", "on"],
      params:
        Map.take(form, ~w(count weeks event_ids group_type_id include_guests? kinds days target))
    }

    case Groups.create_closure_criterion(attrs, actor: socket.assigns.current_user) do
      {:ok, _criterion} ->
        {:noreply, socket |> put_flash(:info, "Requisito agregado.") |> load_track()}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  def handle_event("toggle_required", %{"id" => id}, socket) do
    criterion = Enum.find(socket.assigns.criteria, &(&1.id == id))

    Groups.update_closure_criterion!(criterion, %{required?: !criterion.required?},
      actor: socket.assigns.current_user
    )

    {:noreply, load_track(socket)}
  end

  def handle_event("archive_criterion", %{"id" => id}, socket) do
    criterion = Enum.find(socket.assigns.criteria, &(&1.id == id))
    Groups.destroy_closure_criterion!(criterion, actor: socket.assigns.current_user)
    {:noreply, load_track(socket)}
  end

  def handle_event("create_source", %{"name" => name}, socket) do
    attrs = %{name: String.trim(name), track_id: socket.assigns.track.id}

    case Groups.create_case_source(attrs, actor: socket.assigns.current_user) do
      {:ok, _source} -> {:noreply, load_track(socket)}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Esa fuente ya existe o está vacía.")}
    end
  end

  def handle_event("archive_source", %{"id" => id}, socket) do
    source = Enum.find(socket.assigns.sources, &(&1.id == id))
    Groups.destroy_case_source!(source, actor: socket.assigns.current_user)
    {:noreply, load_track(socket)}
  end

  def handle_event("add_member", %{"profile_id" => profile_id, "role" => role}, socket) do
    attrs = %{
      track_id: socket.assigns.track.id,
      profile_id: profile_id,
      role: String.to_existing_atom(role)
    }

    case Groups.create_track_team_member(attrs, actor: socket.assigns.current_user) do
      {:ok, _member} -> {:noreply, load_track(socket)}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Esa persona ya está en el equipo.")}
    end
  end

  def handle_event("remove_member", %{"id" => id}, socket) do
    member = Enum.find(socket.assigns.team, &(&1.id == id))
    Groups.destroy_track_team_member!(member, actor: socket.assigns.current_user)
    {:noreply, load_track(socket)}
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

  defp reload_tracks(socket) do
    tracks = Groups.list_follow_up_tracks!(actor: socket.assigns.current_user)
    track = Enum.find(tracks, &(&1.id == socket.assigns.track.id))
    socket |> assign(tracks: tracks, track: track) |> load_track()
  end

  defp load_track(%{assigns: %{track: nil}} = socket),
    do: assign(socket, stages: [], reasons: [], team: [], criteria: [], sources: [])

  defp load_track(socket) do
    actor = socket.assigns.current_user
    track_id = socket.assigns.track.id

    stages =
      if socket.assigns.show_archived?,
        do: Groups.list_all_consolidation_stages!(actor: actor, load: [:profiles_count]),
        else: Groups.list_track_stages!(track_id, actor: actor, load: [:profiles_count])

    stages = Enum.filter(stages, &(&1.track_id == track_id))

    assign(socket,
      stages: stages,
      reasons: Groups.list_closure_reasons!(track_id, actor: actor),
      criteria: Groups.list_closure_criteria!(track_id, actor: actor),
      sources: Groups.list_case_sources!(track_id, actor: actor),
      team:
        Groups.list_track_team_members!(
          actor: actor,
          query: [filter: [track_id: track_id]],
          load: [:profile]
        )
    )
  end

  defp error_message(%{errors: [first | _]}), do: Exception.message(first)
  defp error_message(_), do: "No se pudo guardar."

  defp kind_label(kind), do: @criterion_kinds |> List.keyfind!(kind, 0) |> elem(1)

  # One line saying what the criterion demands, from its params.
  defp criterion_summary(%{kind: :manual_check}, _events, _types), do: "Un líder la marca a mano"

  defp criterion_summary(%{kind: :manual_count, params: p}, _events, _types),
    do: "Contador manual, meta #{p["target"]}"

  defp criterion_summary(%{kind: :time_elapsed, params: p}, _events, _types),
    do: "Al menos #{p["days"]} días desde que se abrió el caso"

  defp criterion_summary(%{kind: :activity_count, params: p}, _events, _types) do
    kinds = Enum.map_join(p["kinds"], ", ", &(@activity_kinds |> List.keyfind(&1, 0) |> elem(1)))
    "Al menos #{p["count"]} (#{String.downcase(kinds)})"
  end

  defp criterion_summary(%{kind: :membership, params: p}, _events, types) do
    type = Enum.find(types, &(&1.id == p["group_type_id"]))
    guests = if p["include_guests?"], do: " (invitados cuentan)", else: ""
    "Pertenece a un grupo de tipo #{(type && type.name) || "—"}#{guests}"
  end

  defp criterion_summary(%{kind: :attendance, params: p}, events, _types) do
    names =
      case p["event_ids"] do
        nil -> "eventos que definen presencia"
        ids -> events |> Enum.filter(&(&1.id in ids)) |> Enum.map_join(", ", & &1.title)
      end

    window = if p["weeks"], do: " en las últimas #{p["weeks"]} semanas", else: ""
    "Al menos #{p["count"]} asistencias a #{names}#{window}"
  end

  defp outcome_label(outcome), do: @outcomes |> List.keyfind!(outcome, 0) |> elem(1)
  defp role_label(role), do: @roles |> List.keyfind!(role, 0) |> elem(1)

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:consolidation_stages}
      page_title="Rutas de seguimiento"
      subtitle="Cada ruta tiene sus etapas (las columnas del tablero), sus motivos de cierre y su equipo."
    >
      <:primary_action :if={@organization_id}>
        <button type="button" phx-click="toggle_new_track" class="btn btn-primary btn-sm">
          Nueva ruta
        </button>
      </:primary_action>

      <form
        :if={@creating_track?}
        id="new-track"
        phx-submit="create_track"
        class="mb-4 flex flex-wrap items-end gap-3 rounded-lg border border-base-300 bg-base-100 p-4"
      >
        <label class="flex flex-col gap-1.5">
          <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
            Nombre de la ruta
          </span>
          <input
            type="text"
            name="name"
            autocomplete="off"
            placeholder="p. ej. Nuevo creyente"
            class="h-9 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
          />
        </label>
        <button type="submit" class="btn btn-primary btn-sm">Crear</button>
        <button type="button" phx-click="toggle_new_track" class="btn btn-ghost btn-sm">
          Cancelar
        </button>
      </form>

      <p :if={!@track} class="py-8 text-center text-sm text-base-content/70">
        Todavía no hay rutas. Crea la primera para empezar a dar seguimiento.
      </p>

      <div :if={@track} class="mb-6 flex flex-wrap items-center gap-3">
        <form :if={length(@tracks) > 1} id="track-form" phx-change="select_track">
          <select aria-label="Ruta" name="ruta" class="select select-sm rounded-[7px]">
            <option :for={t <- @tracks} value={t.id} selected={t.id == @track.id}>{t.name}</option>
          </select>
        </form>
        <form id="rename-track" phx-change="rename_track" phx-debounce="blur">
          <input
            type="text"
            name="name"
            value={@track.name}
            aria-label="Nombre de la ruta"
            class="h-8 rounded-[7px] border border-transparent bg-transparent px-2 text-sm font-semibold hover:border-base-300 focus:border-[#bab6b6]"
          />
        </form>
        <button type="button" phx-click="toggle_public_signup" class="btn btn-ghost btn-xs">
          {(@track.public_signup_default? && "✓ Destino del alta pública") ||
            "Hacer destino del alta pública"}
        </button>
        <button
          type="button"
          phx-click="archive_track"
          data-confirm="¿Archivar esta ruta? Sale del tablero; sus casos abiertos se conservan."
          class="link link-hover text-sm text-base-content/70"
        >
          Archivar ruta
        </button>
      </div>

      <div :if={@track}>
        <h2 class="mb-2 text-sm font-semibold">Etapas</h2>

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
            <button type="button" phx-click="toggle_new" class="btn btn-ghost btn-xs ml-2">
              Nueva etapa
            </button>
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
              {stage.profiles_count} {(stage.profiles_count == 1 && "caso") || "casos"}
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
                    "¿Archivar «#{stage.name}»? Sale del tablero; los casos que estén en ella la conservan hasta que alguien los mueva."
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
      </div>

      <section :if={@track} id="closure-reasons" class="mt-8">
        <h2 class="mb-2 text-sm font-semibold">Motivos de cierre</h2>
        <div class="rounded-lg border border-base-300 bg-base-100">
          <div
            :for={reason <- @reasons}
            id={"reason-#{reason.id}"}
            class="flex items-center gap-3 border-b border-base-200 px-4 py-2.5 last:border-0"
          >
            <span class="flex-1 text-sm font-semibold">{reason.name}</span>
            <.admin_pill kind={(reason.outcome == :success && :tag) || :plain}>
              {outcome_label(reason.outcome)}
            </.admin_pill>
            <button
              type="button"
              phx-click="archive_reason"
              phx-value-id={reason.id}
              data-confirm={"¿Archivar «#{reason.name}»?"}
              class="link link-hover text-sm text-base-content/70"
            >
              Archivar
            </button>
          </div>
          <p :if={@reasons == []} class="py-6 text-center text-sm text-base-content/70">
            Sin motivos: nadie podrá cerrar casos de esta ruta.
          </p>
        </div>
        <form
          id="new-reason"
          phx-submit="create_reason"
          class="mt-3 flex flex-wrap items-end gap-3"
        >
          <input
            type="text"
            name="name"
            autocomplete="off"
            placeholder="Nuevo motivo"
            aria-label="Nuevo motivo"
            class="h-9 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
          />
          <select aria-label="Resultado" name="outcome" class="select select-sm rounded-[7px]">
            <option :for={{key, label} <- @outcomes} value={key}>{label}</option>
          </select>
          <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
        </form>
      </section>

      <section :if={@track} id="case-sources" class="mt-8">
        <h2 class="mb-2 text-sm font-semibold">Fuentes (de dónde llegó la persona)</h2>
        <div class="rounded-lg border border-base-300 bg-base-100">
          <div
            :for={source <- @sources}
            id={"source-#{source.id}"}
            class="flex items-center gap-3 border-b border-base-200 px-4 py-2.5 last:border-0"
          >
            <span class="flex-1 text-sm font-semibold">{source.name}</span>
            <button
              type="button"
              phx-click="archive_source"
              phx-value-id={source.id}
              data-confirm={"¿Archivar «#{source.name}»?"}
              class="link link-hover text-sm text-base-content/70"
            >
              Archivar
            </button>
          </div>
          <p :if={@sources == []} class="py-6 text-center text-sm text-base-content/70">
            Sin fuentes: la captura no pedirá de dónde llegó la persona.
          </p>
        </div>
        <form id="new-source" phx-submit="create_source" class="mt-3 flex flex-wrap items-end gap-3">
          <input
            type="text"
            name="name"
            autocomplete="off"
            placeholder="Nueva fuente"
            aria-label="Nueva fuente"
            class="h-9 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
          />
          <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
        </form>
      </section>

      <section :if={@track} id="closure-criteria" class="mt-8">
        <h2 class="mb-2 text-sm font-semibold">Requisitos de cierre</h2>
        <p class="mb-2 text-xs text-base-content/70">
          Para proponer el cierre de un caso de esta ruta deben cumplirse los requisitos obligatorios. La coordinación puede cerrar por excepción sin cumplirlos.
        </p>
        <div class="rounded-lg border border-base-300 bg-base-100">
          <div
            :for={c <- @criteria}
            id={"criterion-#{c.id}"}
            class="flex flex-wrap items-center gap-3 border-b border-base-200 px-4 py-2.5 last:border-0"
          >
            <div class="min-w-0 flex-1">
              <div class="text-sm font-semibold">{c.label}</div>
              <div class="text-xs text-base-content/70">
                {kind_label(c.kind)} · {criterion_summary(c, @events, @group_types)}
              </div>
            </div>
            <button
              type="button"
              phx-click="toggle_required"
              phx-value-id={c.id}
              title="Cambiar entre obligatorio y opcional"
              class="btn btn-ghost btn-xs"
            >
              {(c.required? && "Obligatorio") || "Opcional"}
            </button>
            <button
              type="button"
              phx-click="archive_criterion"
              phx-value-id={c.id}
              data-confirm={"¿Archivar «#{c.label}»? Los casos abiertos dejan de exigirlo; los cerrados conservan lo que se exigía."}
              class="link link-hover text-sm text-base-content/70"
            >
              Archivar
            </button>
          </div>
          <p :if={@criteria == []} class="py-6 text-center text-sm text-base-content/70">
            Sin requisitos: cualquier caso puede proponer su cierre.
          </p>
        </div>

        <form
          id="new-criterion"
          phx-change="criterion_kind"
          phx-submit="create_criterion"
          class="mt-3 flex flex-col gap-3 rounded-lg border border-base-300 bg-base-100 p-4"
        >
          <div class="flex flex-wrap items-end gap-3">
            <label class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                Tipo
              </span>
              <select
                aria-label="Tipo de requisito"
                name="kind"
                class="select select-sm rounded-[7px]"
              >
                <option
                  :for={{key, label} <- @criterion_kinds}
                  value={key}
                  selected={@criterion_kind == key}
                >
                  {label}
                </option>
              </select>
            </label>
            <label class="flex min-w-48 flex-1 flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                Cómo lo verá el líder
              </span>
              <input
                type="text"
                name="label"
                autocomplete="off"
                placeholder="p. ej. Asistió a su grupo"
                class="h-9 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
              />
            </label>
            <label class="flex items-center gap-2 pb-2 text-[13px]">
              <input type="hidden" name="required?" value="false" />
              <input
                type="checkbox"
                name="required?"
                value="true"
                checked
                class="checkbox checkbox-sm"
              /> Obligatorio
            </label>
          </div>

          <div class="flex flex-wrap items-end gap-3">
            <label
              :if={@criterion_kind in [:attendance, :activity_count]}
              class="flex flex-col gap-1.5"
            >
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                Cantidad
              </span>
              <input
                type="number"
                name="count"
                min="1"
                value="1"
                class="h-9 w-24 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
              />
            </label>
            <label :if={@criterion_kind == :attendance} class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                En las últimas (semanas, opcional)
              </span>
              <input
                type="number"
                name="weeks"
                min="1"
                class="h-9 w-24 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
              />
            </label>
            <label :if={@criterion_kind == :attendance} class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                Eventos (vacío = los que definen presencia)
              </span>
              <select name="event_ids[]" multiple class="select select-sm min-h-20 rounded-[7px]">
                <option :for={e <- @events} value={e.id}>{e.title}</option>
              </select>
            </label>
            <label :if={@criterion_kind == :membership} class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                Tipo de grupo
              </span>
              <select
                name="group_type_id"
                aria-label="Tipo de grupo"
                class="select select-sm rounded-[7px]"
              >
                <option :for={t <- @group_types} value={t.id}>{t.name}</option>
              </select>
            </label>
            <label
              :if={@criterion_kind == :membership}
              class="flex items-center gap-2 pb-2 text-[13px]"
            >
              <input type="hidden" name="include_guests?" value="false" />
              <input type="checkbox" name="include_guests?" value="true" class="checkbox checkbox-sm" />
              Los invitados cuentan
            </label>
            <fieldset
              :if={@criterion_kind == :activity_count}
              class="flex flex-wrap items-center gap-3 pb-2"
            >
              <label
                :for={{key, label} <- @activity_kinds}
                class="flex items-center gap-1.5 text-[13px]"
              >
                <input
                  type="checkbox"
                  name="kinds[]"
                  value={key}
                  checked={key == "visit"}
                  class="checkbox checkbox-sm"
                />
                {label}
              </label>
            </fieldset>
            <label :if={@criterion_kind == :time_elapsed} class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                Días
              </span>
              <input
                type="number"
                name="days"
                min="1"
                value="30"
                class="h-9 w-24 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
              />
            </label>
            <label :if={@criterion_kind == :manual_count} class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                Meta
              </span>
              <input
                type="number"
                name="target"
                min="1"
                value="1"
                class="h-9 w-24 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
              />
            </label>
            <button type="submit" class="btn btn-primary btn-sm">Agregar requisito</button>
          </div>
        </form>
      </section>

      <section :if={@track} id="track-team" class="mt-8">
        <h2 class="mb-2 text-sm font-semibold">Equipo de la ruta</h2>
        <div class="rounded-lg border border-base-300 bg-base-100">
          <div
            :for={member <- @team}
            id={"member-#{member.id}"}
            class="flex items-center gap-3 border-b border-base-200 px-4 py-2.5 last:border-0"
          >
            <span class="flex-1 text-sm font-semibold">{member.profile.name}</span>
            <.admin_pill kind={:tag}>{role_label(member.role)}</.admin_pill>
            <button
              type="button"
              phx-click="remove_member"
              phx-value-id={member.id}
              class="link link-hover text-sm text-base-content/70"
            >
              Quitar
            </button>
          </div>
          <p :if={@team == []} class="py-6 text-center text-sm text-base-content/70">
            Sin equipo: solo los administradores y quienes gestionan a la persona pueden operar esta ruta.
          </p>
        </div>
        <form id="new-member" phx-submit="add_member" class="mt-3 flex flex-wrap items-end gap-3">
          <select aria-label="Persona" name="profile_id" class="select select-sm rounded-[7px]">
            <option :for={p <- @profiles} value={p.id}>{p.name}</option>
          </select>
          <select aria-label="Rol" name="role" class="select select-sm rounded-[7px]">
            <option :for={{key, label} <- @roles} value={key}>{label}</option>
          </select>
          <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
        </form>
      </section>
    </Layouts.admin>
    """
  end
end
