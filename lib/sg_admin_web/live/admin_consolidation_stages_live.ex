defmodule SgAdminWeb.AdminConsolidationStagesLive do
  @moduledoc """
  Rutas de seguimiento (`/admin/consolidation`) — ETAPA_9.md §3/9a y
  ETAPA_10.md §6d.

  Dos vistas en la misma ruta:

    * Listado   — `/admin/consolidation` (`?ver=todas` incluye archivadas)
    * Detalle   — `/admin/consolidation?ruta=ID&tab=etapas|requisitos|motivos|fuentes|equipo`

  Los eventos de escritura son los de antes; lo nuevo es la navegación
  (`handle_params/3`), las pestañas y el rol editable del equipo
  (`set_role`, vía `FollowUp.update_track_team_member/3`).
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.{Accounts, FollowUp, Groups}

  @tabs ~w(etapas requisitos motivos fuentes equipo)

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
  @criterion_help %{
    manual_check: "Un líder la marca a mano (sí / no).",
    manual_count: "Un líder suma avances hasta alcanzar una meta.",
    attendance: "Se cumple con asistencias registradas a eventos.",
    activity_count: "Se cumple con visitas, llamadas u otros contactos registrados.",
    membership: "Se cumple al integrarse a un tipo de grupo.",
    time_elapsed: "Se cumple tras cierto número de días desde que se abrió el caso."
  }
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
       creating_track?: false,
       creating_criterion?: false,
       form_key: 0,
       q: "",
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
    socket =
      socket
      |> assign(
        tab: if(params["tab"] in @tabs, do: params["tab"], else: "etapas"),
        seg: if(params["ver"] == "todas", do: "todas", else: "activas")
      )
      |> load_tracks(params["ruta"])

    {:noreply, socket}
  end

  # ── Listado ────────────────────────────────────────────────────────────

  @impl true
  def handle_event("search", %{"q" => q}, socket), do: {:noreply, assign(socket, q: q)}

  def handle_event("toggle_new_track", _params, socket) do
    {:noreply, assign(socket, creating_track?: !socket.assigns.creating_track?)}
  end

  def handle_event("create_track", %{"name" => name}, socket) do
    attrs = %{name: String.trim(name), organization_id: socket.assigns.organization_id}

    case FollowUp.create_follow_up_track(attrs, actor: socket.assigns.current_user) do
      {:ok, track} ->
        {:noreply,
         socket
         |> assign(creating_track?: false)
         |> put_flash(:info, "Ruta «#{attrs.name}» creada")
         |> push_patch(to: track_path(track.id))}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "Ese nombre ya existe o está vacío.")}
    end
  end

  def handle_event("unarchive_track", %{"id" => id}, socket) do
    track = Enum.find(socket.assigns.tracks, &(&1.id == id))
    FollowUp.unarchive_follow_up_track!(track, actor: socket.assigns.current_user)
    {:noreply, load_tracks(socket, nil)}
  end

  # ── Encabezado de la ruta ──────────────────────────────────────────────

  def handle_event("rename_track", %{"name" => name}, socket) do
    case FollowUp.update_follow_up_track(socket.assigns.track, %{name: String.trim(name)},
           actor: socket.assigns.current_user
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
      do: FollowUp.clear_public_signup_default!(track, actor: actor),
      else: FollowUp.set_public_signup_default!(track, actor: actor)

    {:noreply, reload_tracks(socket)}
  end

  def handle_event("archive_track", _params, socket) do
    FollowUp.destroy_follow_up_track!(socket.assigns.track, actor: socket.assigns.current_user)
    {:noreply, push_patch(socket, to: ~p"/admin/consolidation")}
  end

  # ── Etapas ─────────────────────────────────────────────────────────────

  def handle_event("toggle_archived", _params, socket) do
    {:noreply,
     socket
     |> assign(show_archived?: !socket.assigns.show_archived?)
     |> load_track()}
  end

  def handle_event("create", %{"name" => name}, socket) do
    attrs = %{name: String.trim(name), track_id: socket.assigns.track.id}

    case FollowUp.create_consolidation_stage(attrs, actor: socket.assigns.current_user) do
      {:ok, _stage} -> {:noreply, socket |> bump_form() |> reload_tracks()}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Ese nombre ya existe o está vacío.")}
    end
  end

  def handle_event("rename", %{"stage_id" => id, "name" => name}, socket) do
    actor = socket.assigns.current_user
    stage = find_stage(socket, id)

    case FollowUp.update_consolidation_stage(stage, %{name: String.trim(name)}, actor: actor) do
      {:ok, _stage} ->
        {:noreply, reload_tracks(socket)}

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
    neighbor = if index && dir == "up", do: index - 1, else: (index || 0) + 1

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
      do: FollowUp.unarchive_consolidation_stage!(stage, actor: actor),
      else: FollowUp.destroy_consolidation_stage!(stage, actor: actor)

    {:noreply, reload_tracks(socket)}
  end

  # ── Requisitos ─────────────────────────────────────────────────────────

  def handle_event("toggle_new_criterion", _params, socket) do
    {:noreply, assign(socket, creating_criterion?: !socket.assigns.creating_criterion?)}
  end

  # Lo dispara tanto phx-click de los botones de tipo (phx-value-kind) como
  # el phx-change del formulario (campo oculto `kind`).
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

    case FollowUp.create_closure_criterion(attrs, actor: socket.assigns.current_user) do
      {:ok, _criterion} ->
        {:noreply,
         socket
         |> assign(creating_criterion?: false)
         |> bump_form()
         |> put_flash(:info, "Requisito agregado.")
         |> load_track()}

      {:error, error} ->
        {:noreply, put_flash(socket, :error, error_message(error))}
    end
  end

  def handle_event("toggle_required", %{"id" => id}, socket) do
    criterion = Enum.find(socket.assigns.criteria, &(&1.id == id))

    FollowUp.update_closure_criterion!(criterion, %{required?: !criterion.required?},
      actor: socket.assigns.current_user
    )

    {:noreply, load_track(socket)}
  end

  def handle_event("archive_criterion", %{"id" => id}, socket) do
    criterion = Enum.find(socket.assigns.criteria, &(&1.id == id))
    FollowUp.destroy_closure_criterion!(criterion, actor: socket.assigns.current_user)
    {:noreply, socket |> load_track() |> reload_tracks()}
  end

  # ── Motivos ────────────────────────────────────────────────────────────

  def handle_event("create_reason", %{"name" => name, "outcome" => outcome}, socket) do
    attrs = %{
      name: String.trim(name),
      outcome: String.to_existing_atom(outcome),
      track_id: socket.assigns.track.id
    }

    case FollowUp.create_closure_reason(attrs, actor: socket.assigns.current_user) do
      {:ok, _reason} -> {:noreply, socket |> bump_form() |> load_track()}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Ese motivo ya existe o está vacío.")}
    end
  end

  def handle_event("archive_reason", %{"id" => id}, socket) do
    reason = Enum.find(socket.assigns.reasons, &(&1.id == id))
    FollowUp.destroy_closure_reason!(reason, actor: socket.assigns.current_user)
    {:noreply, load_track(socket)}
  end

  # ── Fuentes ────────────────────────────────────────────────────────────

  def handle_event("create_source", %{"name" => name}, socket) do
    attrs = %{name: String.trim(name), track_id: socket.assigns.track.id}

    case FollowUp.create_case_source(attrs, actor: socket.assigns.current_user) do
      {:ok, _source} -> {:noreply, socket |> bump_form() |> load_track()}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Esa fuente ya existe o está vacía.")}
    end
  end

  def handle_event("archive_source", %{"id" => id}, socket) do
    source = Enum.find(socket.assigns.sources, &(&1.id == id))
    FollowUp.destroy_case_source!(source, actor: socket.assigns.current_user)
    {:noreply, load_track(socket)}
  end

  # ── Equipo ─────────────────────────────────────────────────────────────

  # `person` llega del <input list>: se resuelve por nombre exacto.
  def handle_event("add_member", %{"person" => person, "role" => role}, socket) do
    wanted = person |> String.trim() |> String.downcase()
    profile = Enum.find(socket.assigns.profiles, &(String.downcase(&1.name) == wanted))

    if profile do
      attrs = %{
        track_id: socket.assigns.track.id,
        profile_id: profile.id,
        role: String.to_existing_atom(role)
      }

      case FollowUp.create_track_team_member(attrs, actor: socket.assigns.current_user) do
        {:ok, _member} ->
          {:noreply, socket |> bump_form() |> load_track() |> reload_tracks()}

        {:error, _} ->
          {:noreply, put_flash(socket, :error, "Esa persona ya está en el equipo.")}
      end
    else
      {:noreply, put_flash(socket, :error, "Elige a una persona de la lista.")}
    end
  end

  def handle_event("set_role", %{"member_id" => id, "role" => role}, socket) do
    member = Enum.find(socket.assigns.team, &(&1.id == id))

    FollowUp.update_track_team_member!(member, %{role: String.to_existing_atom(role)},
      actor: socket.assigns.current_user
    )

    {:noreply, load_track(socket)}
  end

  def handle_event("remove_member", %{"id" => id}, socket) do
    member = Enum.find(socket.assigns.team, &(&1.id == id))
    FollowUp.destroy_track_team_member!(member, actor: socket.assigns.current_user)
    {:noreply, socket |> load_track() |> reload_tracks()}
  end

  # ── Datos ──────────────────────────────────────────────────────────────

  # Rewrites `position` as the list index, touching only rows that moved.
  defp renumber(stages, actor) do
    stages
    |> Enum.with_index()
    |> Enum.each(fn {stage, position} ->
      if stage.position != position,
        do: FollowUp.update_consolidation_stage!(stage, %{position: position}, actor: actor)
    end)
  end

  defp find_stage(socket, id), do: Enum.find(socket.assigns.stages, &(&1.id == id))

  defp bump_form(socket), do: assign(socket, form_key: socket.assigns.form_key + 1)

  defp track_path(id, tab \\ "etapas"), do: ~p"/admin/consolidation?ruta=#{id}&tab=#{tab}"

  # Todas las rutas (con archivadas) + lo necesario para las tarjetas del
  # listado. `track_id` es nil en el listado.
  defp load_tracks(socket, track_id) do
    tracks =
      FollowUp.list_all_follow_up_tracks!(
        actor: socket.assigns.current_user,
        load: [:open_cases_count, :team, stages: [:profiles_count]]
      )

    track = track_id && Enum.find(tracks, &(&1.id == track_id))

    socket
    |> assign(tracks: tracks, track: track)
    |> load_track()
  end

  defp reload_tracks(%{assigns: %{track: nil}} = socket), do: load_tracks(socket, nil)
  defp reload_tracks(socket), do: load_tracks(socket, socket.assigns.track.id)

  defp load_track(%{assigns: %{track: nil}} = socket),
    do: assign(socket, stages: [], reasons: [], team: [], criteria: [], sources: [])

  defp load_track(socket) do
    actor = socket.assigns.current_user
    track_id = socket.assigns.track.id

    stages =
      if socket.assigns.show_archived?,
        do: FollowUp.list_all_consolidation_stages!(actor: actor, load: [:profiles_count]),
        else: FollowUp.list_track_stages!(track_id, actor: actor, load: [:profiles_count])

    stages = Enum.filter(stages, &(&1.track_id == track_id))

    assign(socket,
      stages: stages,
      reasons: FollowUp.list_closure_reasons!(track_id, actor: actor),
      criteria: FollowUp.list_closure_criteria!(track_id, actor: actor),
      sources: FollowUp.list_case_sources!(track_id, actor: actor),
      team:
        FollowUp.list_track_team_members!(
          actor: actor,
          query: [filter: [track_id: track_id]],
          load: [:profile]
        )
    )
  end

  defp error_message(%{errors: [first | _]}), do: Exception.message(first)
  defp error_message(_), do: "No se pudo guardar."

  # ── Helpers de vista ───────────────────────────────────────────────────

  defp kind_label(kind), do: @criterion_kinds |> List.keyfind!(kind, 0) |> elem(1)

  defp active_stages(track),
    do: track.stages |> Enum.reject(& &1.archived_at) |> Enum.sort_by(& &1.position)

  defp visible_tracks(tracks, seg, q) do
    q = q |> String.trim() |> String.downcase()

    Enum.filter(tracks, fn t ->
      (seg == "todas" or is_nil(t.archived_at)) and String.contains?(String.downcase(t.name), q)
    end)
  end

  defp tab_defs(assigns) do
    [
      {"etapas", "Etapas", length(Enum.reject(assigns.stages, & &1.archived_at))},
      {"requisitos", "Requisitos de cierre", length(assigns.criteria)},
      {"motivos", "Motivos de cierre", length(assigns.reasons)},
      {"fuentes", "Fuentes", length(assigns.sources)},
      {"equipo", "Equipo", length(assigns.team)}
    ]
  end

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

  defp initials(name) do
    name |> String.split() |> Enum.take(2) |> Enum.map_join(&String.first/1) |> String.upcase()
  end

  defp plural(1, one, _many), do: "1 #{one}"
  defp plural(n, _one, many), do: "#{n} #{many}"

  # ── Render ─────────────────────────────────────────────────────────────

  @impl true
  def render(%{track: nil} = assigns), do: render_list(assigns)
  def render(assigns), do: render_detail(assigns)

  defp render_list(assigns) do
    assigns = assign(assigns, :rows, visible_tracks(assigns.tracks, assigns.seg, assigns.q))

    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:consolidation_stages}
      page_title="Rutas de seguimiento"
      subtitle="Cada ruta define las etapas por las que avanza una persona hasta que su caso se cierra."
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

      <div class="mb-4 flex flex-wrap items-center gap-3">
        <div class="inline-flex gap-0.5 rounded-[7px] border border-base-300 bg-base-200 p-0.5">
          <.link
            :for={{key, label} <- [{"activas", "Activas"}, {"todas", "Todas"}]}
            patch={
              if key == "todas",
                do: ~p"/admin/consolidation?ver=todas",
                else: ~p"/admin/consolidation"
            }
            class={[
              "whitespace-nowrap rounded-[5px] px-3 py-1 text-xs transition-colors",
              (@seg == key && "bg-base-100 font-semibold shadow-sm") ||
                "font-medium text-base-content/60"
            ]}
          >
            {label}
          </.link>
        </div>
        <form id="track-search" phx-change="search" phx-submit="search">
          <input
            type="search"
            name="q"
            value={@q}
            phx-debounce="200"
            autocomplete="off"
            placeholder="Buscar ruta…"
            aria-label="Buscar ruta"
            class="h-9 w-64 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
          />
        </form>
      </div>

      <div class="flex flex-col gap-2.5">
        <div
          :for={t <- @rows}
          id={"track-#{t.id}"}
          class={[
            "rounded-lg border border-base-300 bg-base-100 px-4 py-3.5 hover:border-[#bab6b6]",
            t.archived_at && "opacity-60"
          ]}
        >
          <div class="flex flex-wrap items-center gap-2.5">
            <.link patch={track_path(t.id)} class="text-base font-bold hover:underline">
              {t.name}
            </.link>
            <span
              :if={t.public_signup_default?}
              class="rounded-full bg-warning px-2.5 py-0.5 text-xs font-semibold text-warning-content"
            >
              Alta pública
            </span>
            <.admin_pill :if={t.archived_at} kind={:tag}>Archivada</.admin_pill>
            <span class="flex-1"></span>
            <span class="whitespace-nowrap text-[13px] text-base-content/70">
              {plural(length(active_stages(t)), "etapa", "etapas")} · {plural(
                t.open_cases_count,
                "caso abierto",
                "casos abiertos"
              )} · {length(t.team)} en el equipo
            </span>
            <button
              :if={t.archived_at}
              type="button"
              phx-click="unarchive_track"
              phx-value-id={t.id}
              class="link link-hover text-sm text-primary"
            >
              Restaurar
            </button>
            <.link
              :if={!t.archived_at}
              patch={track_path(t.id)}
              class="text-[13px] font-semibold text-primary"
            >
              Abrir →
            </.link>
          </div>
          <div class="mt-3 flex flex-wrap items-center gap-1.5 text-[13px]">
            <span :for={s <- active_stages(t)} class="inline-flex items-center gap-1.5">
              <span class="inline-flex items-center gap-1.5 whitespace-nowrap rounded-full border border-base-300 bg-base-200 px-2.5 py-0.5">
                {s.name} <b>{s.profiles_count}</b>
              </span>
              <span class="text-[#bab6b6]">›</span>
            </span>
            <span class="text-base-content/70">Cierre</span>
          </div>
        </div>
        <p :if={@rows == []} class="py-8 text-center text-sm text-base-content/70">
          <%= if @tracks == [] do %>
            Todavía no hay rutas. Crea la primera para empezar a dar seguimiento.
          <% else %>
            Ninguna ruta coincide.
          <% end %>
        </p>
      </div>
    </Layouts.admin>
    """
  end

  defp render_detail(assigns) do
    assigns = assign(assigns, :tab_defs, tab_defs(assigns))

    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:consolidation_stages}
      page_title="Rutas de seguimiento"
    >
      <div class="mb-1">
        <.link
          patch={~p"/admin/consolidation"}
          class="text-xs text-base-content/70 hover:text-primary"
        >
          ‹ Rutas de seguimiento
        </.link>
      </div>

      <div class="mb-3 flex flex-wrap items-center gap-3">
        <form id="rename-track" phx-change="rename_track" phx-debounce="blur" class="min-w-60 flex-1">
          <input
            type="text"
            name="name"
            value={@track.name}
            aria-label="Nombre de la ruta"
            class="h-10 w-full rounded-[7px] border border-transparent bg-transparent px-2 text-2xl font-bold tracking-tight hover:border-base-300 focus:border-[#bab6b6]"
          />
        </form>
        <button
          type="button"
          role="switch"
          aria-checked={to_string(@track.public_signup_default?)}
          phx-click="toggle_public_signup"
          class="flex items-center gap-2.5 whitespace-nowrap rounded-full border border-base-300 bg-base-100 py-1.5 pl-2 pr-3.5 text-[13px] font-medium"
        >
          <span class={[
            "relative inline-block h-5 w-[34px] rounded-full",
            (@track.public_signup_default? && "bg-primary") || "bg-[#bab6b6]"
          ]}>
            <span class={[
              "absolute top-0.5 size-4 rounded-full bg-white",
              (@track.public_signup_default? && "left-4") || "left-0.5"
            ]}></span>
          </span>
          Destino del alta pública
        </button>
        <button
          type="button"
          phx-click="archive_track"
          data-confirm="¿Archivar esta ruta? Sale del tablero; sus casos abiertos se conservan."
          class="btn btn-ghost btn-sm whitespace-nowrap text-base-content/70 hover:text-primary"
        >
          Archivar ruta
        </button>
      </div>

      <p
        :if={@track.public_signup_default?}
        class="mb-3 rounded-[7px] bg-warning px-3 py-2 text-[13px] text-warning-content"
      >
        Las personas que se registren en el formulario público entrarán a esta ruta.
      </p>

      <nav class="mb-5 flex gap-1 overflow-x-auto border-b border-base-300">
        <.link
          :for={{key, label, count} <- @tab_defs}
          patch={track_path(@track.id, key)}
          class={[
            "-mb-px whitespace-nowrap border-b-2 px-3 py-2.5 text-sm",
            (@tab == key && "border-primary font-bold") ||
              "border-transparent font-medium text-base-content/70 hover:text-base-content"
          ]}
        >
          {label} <span class="ml-0.5 text-xs font-medium text-base-content/70">{count}</span>
        </.link>
      </nav>

      <.stages_panel :if={@tab == "etapas"} {assigns} />
      <.criteria_panel :if={@tab == "requisitos"} {assigns} />
      <.reasons_panel :if={@tab == "motivos"} {assigns} />
      <.sources_panel :if={@tab == "fuentes"} {assigns} />
      <.team_panel :if={@tab == "equipo"} {assigns} />
    </Layouts.admin>
    """
  end

  # ── Etapas ──

  defp stages_panel(assigns) do
    ~H"""
    <section id="stages">
      <div class="mb-3 flex flex-wrap items-center justify-between gap-3">
        <p class="text-[13px] text-base-content/70">
          Orden en que avanza cada caso por el tablero. Usa las flechas para reordenar.
        </p>
        <label class="flex items-center gap-2 whitespace-nowrap text-[13px]">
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
          class={[
            "flex items-center gap-3 border-b border-base-200 px-4 py-2.5",
            stage.archived_at && "opacity-60"
          ]}
        >
          <span class="flex size-[26px] flex-none items-center justify-center rounded-full bg-neutral text-xs font-semibold text-neutral-content">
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
              aria-label="Nombre de la etapa"
              class="h-8 w-full rounded-[7px] border border-transparent bg-transparent px-2 text-sm font-semibold hover:border-base-300 focus:border-[#bab6b6]"
            />
          </form>
          <span class="whitespace-nowrap text-xs text-base-content/70">
            {plural(stage.profiles_count, "caso", "casos")}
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
              "link link-hover min-w-16 text-right text-sm",
              (stage.archived_at && "text-primary") || "text-base-content/70"
            ]}
          >
            {(stage.archived_at && "Restaurar") || "Archivar"}
          </button>
        </div>
        <p :if={@stages == []} class="py-8 text-center text-sm text-base-content/70">
          Todavía no hay etapas. Agrega la primera abajo para usar el tablero de consolidación.
        </p>
        <form
          id={"new-stage-#{@form_key}"}
          phx-submit="create"
          class="flex gap-2 bg-base-200 px-4 py-2.5"
        >
          <input
            type="text"
            name="name"
            autocomplete="off"
            placeholder="+ Nueva etapa (Enter para agregar)"
            aria-label="Nueva etapa"
            class="h-9 min-w-0 flex-1 rounded-[7px] border border-dashed border-[#bab6b6] bg-base-100 px-3 text-sm"
          />
          <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
        </form>
      </div>
    </section>
    """
  end

  # ── Requisitos ──

  defp criteria_panel(assigns) do
    {required, optional} = Enum.split_with(assigns.criteria, & &1.required?)

    assigns =
      assigns
      |> assign(
        :groups,
        Enum.reject([{"Obligatorios", required}, {"Opcionales", optional}], fn {_, l} ->
          l == []
        end)
      )
      |> assign(:help, @criterion_help[assigns.criterion_kind])

    ~H"""
    <section id="closure-criteria" class="flex flex-col gap-4">
      <p class="max-w-xl text-[13px] text-base-content/70">
        Para proponer el cierre de un caso se deben cumplir los requisitos obligatorios. La coordinación puede cerrar por excepción sin cumplirlos.
      </p>

      <div :for={{title, items} <- @groups} class="flex flex-col gap-1.5">
        <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
          {title}
        </h3>
        <div class="rounded-lg border border-base-300 bg-base-100">
          <div
            :for={c <- items}
            id={"criterion-#{c.id}"}
            class="flex flex-wrap items-center gap-3 border-b border-base-200 px-4 py-2.5 last:border-0"
          >
            <div class="min-w-48 flex-1">
              <div class="text-sm font-semibold">{c.label}</div>
              <div class="mt-0.5 text-xs text-base-content/70">
                <span class="mr-1.5 rounded-full border border-base-300 px-2 py-px">
                  {kind_label(c.kind)}
                </span>
                {criterion_summary(c, @events, @group_types)}
              </div>
            </div>
            <button
              type="button"
              phx-click="toggle_required"
              phx-value-id={c.id}
              title="Cambiar entre obligatorio y opcional"
              class={[
                "h-7 rounded-full border px-3 text-xs font-semibold",
                (c.required? && "border-neutral bg-neutral text-neutral-content") ||
                  "border-base-300 bg-base-100 text-base-content/70"
              ]}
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
        </div>
      </div>

      <p
        :if={@criteria == []}
        class="rounded-lg border border-base-300 bg-base-100 py-6 text-center text-sm text-base-content/70"
      >
        Sin requisitos: cualquier caso puede proponer su cierre.
      </p>

      <button
        :if={!@creating_criterion?}
        type="button"
        phx-click="toggle_new_criterion"
        class="btn btn-primary btn-sm self-start"
      >
        Nuevo requisito
      </button>

      <form
        :if={@creating_criterion?}
        id={"new-criterion-#{@form_key}"}
        phx-change="criterion_kind"
        phx-submit="create_criterion"
        class="flex flex-col gap-3.5 rounded-lg border border-[#bab6b6] bg-base-100 p-4"
      >
        <h3 class="text-sm font-bold">Nuevo requisito</h3>
        <input type="hidden" name="kind" value={@criterion_kind} />

        <div class="flex flex-col gap-1.5">
          <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
            1. ¿Qué se va a medir?
          </span>
          <div class="flex flex-wrap gap-1.5">
            <button
              :for={{key, label} <- @criterion_kinds}
              type="button"
              phx-click="criterion_kind"
              phx-value-kind={key}
              class={[
                "rounded-[7px] border px-3 py-1.5 text-[13px]",
                (@criterion_kind == key &&
                   "border-neutral bg-neutral font-semibold text-neutral-content") ||
                  "border-[#bab6b6] bg-base-100"
              ]}
            >
              {label}
            </button>
          </div>
          <span class="text-xs text-base-content/70">{@help}</span>
        </div>

        <div class="flex flex-wrap items-end gap-3">
          <label class="flex min-w-56 flex-1 flex-col gap-1.5">
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
              2. Cómo lo verá el líder
            </span>
            <input
              type="text"
              name="label"
              autocomplete="off"
              placeholder="p. ej. Asistió a su grupo"
              class="h-9 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
            />
          </label>

          <%!-- Campos propios de cada tipo: los mismos de antes --%>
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
            <input
              type="checkbox"
              name="include_guests?"
              value="true"
              class="checkbox checkbox-sm"
            /> Los invitados cuentan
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
        </div>

        <div class="flex flex-wrap items-center justify-between gap-3">
          <label class="flex items-center gap-2 text-[13px]">
            <input type="hidden" name="required?" value="false" />
            <input
              type="checkbox"
              name="required?"
              value="true"
              checked
              class="checkbox checkbox-sm"
            /> Obligatorio para proponer el cierre
          </label>
          <div class="flex gap-2">
            <button type="button" phx-click="toggle_new_criterion" class="btn btn-ghost btn-sm">
              Cancelar
            </button>
            <button type="submit" class="btn btn-primary btn-sm">Agregar requisito</button>
          </div>
        </div>
      </form>
    </section>
    """
  end

  # ── Motivos ──

  defp reasons_panel(assigns) do
    assigns = assign(assigns, :by_outcome, Enum.group_by(assigns.reasons, & &1.outcome))

    ~H"""
    <section id="closure-reasons" class="flex flex-col gap-4">
      <p class="text-[13px] text-base-content/70">
        Opciones que se muestran al cerrar un caso, agrupadas por resultado.
      </p>
      <p
        :if={@reasons == []}
        class="rounded-lg border border-base-300 bg-base-100 py-6 text-center text-sm text-base-content/70"
      >
        Sin motivos: nadie podrá cerrar casos de esta ruta.
      </p>
      <div :for={{key, label} <- @outcomes} :if={@by_outcome[key]} class="flex flex-col gap-1.5">
        <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
          {label}
        </h3>
        <div class="rounded-lg border border-base-300 bg-base-100">
          <div
            :for={reason <- @by_outcome[key]}
            id={"reason-#{reason.id}"}
            class="flex items-center gap-3 border-b border-base-200 px-4 py-2.5 last:border-0"
          >
            <span class="flex-1 text-sm font-semibold">{reason.name}</span>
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
        </div>
      </div>
      <form
        id={"new-reason-#{@form_key}"}
        phx-submit="create_reason"
        class="flex flex-wrap items-end gap-3"
      >
        <input
          type="text"
          name="name"
          autocomplete="off"
          placeholder="Nuevo motivo"
          aria-label="Nuevo motivo"
          class="h-9 min-w-48 flex-1 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
        />
        <select aria-label="Resultado" name="outcome" class="select select-sm rounded-[7px]">
          <option :for={{key, label} <- @outcomes} value={key}>{label}</option>
        </select>
        <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
      </form>
    </section>
    """
  end

  # ── Fuentes ──

  defp sources_panel(assigns) do
    ~H"""
    <section id="case-sources" class="flex flex-col gap-3">
      <p class="text-[13px] text-base-content/70">De dónde llegó la persona.</p>
      <p :if={@sources == []} class="text-sm text-base-content/70">
        Sin fuentes: la captura no pedirá de dónde llegó la persona.
      </p>
      <div class="flex flex-wrap gap-2">
        <span
          :for={source <- @sources}
          id={"source-#{source.id}"}
          class="flex items-center gap-1.5 rounded-full border border-base-300 bg-base-100 py-1.5 pl-3.5 pr-1.5 text-sm font-semibold"
        >
          {source.name}
          <button
            type="button"
            phx-click="archive_source"
            phx-value-id={source.id}
            data-confirm={"¿Archivar «#{source.name}»?"}
            aria-label={"Archivar #{source.name}"}
            class="flex size-6 items-center justify-center rounded-full text-base-content/70 hover:bg-warning hover:text-primary"
          >
            ×
          </button>
        </span>
      </div>
      <form
        id={"new-source-#{@form_key}"}
        phx-submit="create_source"
        class="flex flex-wrap items-end gap-3"
      >
        <input
          type="text"
          name="name"
          autocomplete="off"
          placeholder="Nueva fuente"
          aria-label="Nueva fuente"
          class="h-9 min-w-48 max-w-xs flex-1 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
        />
        <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
      </form>
    </section>
    """
  end

  # ── Equipo ──

  defp team_panel(assigns) do
    ~H"""
    <section id="track-team" class="flex flex-col gap-3">
      <p class="text-[13px] text-base-content/70">
        Coordinación administra la ruta. Captura registra avances en los casos.
      </p>
      <div class="rounded-lg border border-base-300 bg-base-100">
        <div
          :for={member <- @team}
          id={"member-#{member.id}"}
          class="flex items-center gap-3 border-b border-base-200 px-4 py-2.5 last:border-0"
        >
          <span class="flex size-8 flex-none items-center justify-center rounded-full bg-base-300 text-xs font-bold">
            {initials(member.profile.name)}
          </span>
          <span class="flex-1 text-sm font-semibold">{member.profile.name}</span>
          <form id={"role-#{member.id}"} phx-change="set_role">
            <input type="hidden" name="member_id" value={member.id} />
            <select aria-label="Rol" name="role" class="select select-sm rounded-[7px]">
              <option :for={{key, label} <- @roles} value={key} selected={member.role == key}>
                {label}
              </option>
            </select>
          </form>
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
      <form
        id={"new-member-#{@form_key}"}
        phx-submit="add_member"
        class="flex flex-wrap items-end gap-3"
      >
        <input
          type="text"
          name="person"
          list="profiles-list"
          autocomplete="off"
          placeholder="Buscar persona…"
          aria-label="Persona"
          class="h-9 min-w-48 max-w-xs flex-1 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
        />
        <datalist id="profiles-list">
          <option :for={p <- @profiles} value={p.name}></option>
        </datalist>
        <select aria-label="Rol" name="role" class="select select-sm rounded-[7px]">
          <option :for={{key, label} <- @roles} value={key} selected={key == :capture}>
            {label}
          </option>
        </select>
        <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
      </form>
    </section>
    """
  end
end
