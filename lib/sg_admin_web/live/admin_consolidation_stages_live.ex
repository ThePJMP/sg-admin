defmodule SgAdminWeb.AdminConsolidationStagesLive do
  @moduledoc """
  Rutas de seguimiento (`/admin/consolidation`) — ETAPA_9.md §3/9a y
  ETAPA_10.md §6d.

  Dos vistas en la misma ruta:

    * Listado   — `/admin/consolidation` (`?filter=all` incluye archivadas)
    * Detalle   — `/admin/consolidation?track=ID&tab=stages|criteria|reasons|sources|team`

  Los eventos de escritura son los de antes; lo nuevo es la navegación
  (`handle_params/3`), las pestañas y el rol editable del equipo
  (`set_role`, vía `FollowUp.update_track_team_member/3`).
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.{Accounts, FollowUp, Groups}
  alias SgAdminWeb.ConsolidationAdmin.{CriteriaPanel, Helpers, TrackDetail, TrackList}

  @tabs ~w(stages criteria reasons sources tasks rules team)

  @outcomes [{:success, "Éxito"}, {:lost, "Perdido"}, {:other, "Otro"}]
  @roles [{:coordinator, "Coordinación"}, {:capture, "Registro"}]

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
       page_title: "Procesos de seguimiento",
       organization_id: organization_id,
       show_archived?: false,
       creating_track?: false,
       creating_criterion?: false,
       form_key: 0,
       q: "",
       profiles: Accounts.list_profiles!(actor: actor, query: [sort: [name: :asc]]),
       groups: [],
       outcomes: @outcomes,
       criterion_kinds: CriteriaPanel.criterion_kinds(),
       activity_kinds: CriteriaPanel.activity_kinds(),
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
        tab: if(params["tab"] in @tabs, do: params["tab"], else: "stages"),
        seg: if(params["filter"] == "all", do: "all", else: "active")
      )
      |> load_tracks(params["track"])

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
         |> put_flash(:info, "Proceso «#{attrs.name}» creado")
         |> push_patch(to: Helpers.track_path(track.id))}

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

  def handle_event("toggle_absence_followup", _params, socket) do
    actor = socket.assigns.current_user
    track = socket.assigns.track

    if track.absence_followup?,
      do: FollowUp.clear_absence_followup!(track, actor: actor),
      else: FollowUp.set_absence_followup!(track, actor: actor)

    {:noreply, reload_tracks(socket)}
  end

  def handle_event("set_report_weekday", %{"weekday" => weekday}, socket) do
    weekday =
      case Integer.parse(weekday) do
        {day, ""} when day in 1..7 -> day
        _ -> nil
      end

    FollowUp.update_follow_up_track!(socket.assigns.track, %{report_weekday: weekday},
      actor: socket.assigns.current_user
    )

    {:noreply, reload_tracks(socket)}
  end

  def handle_event("set_aging_days", %{"days" => days}, socket) do
    FollowUp.update_follow_up_track!(socket.assigns.track, %{aging_days: positive_days(days)},
      actor: socket.assigns.current_user
    )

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

  def handle_event("set_sla_days", %{"stage_id" => id, "days" => days}, socket) do
    FollowUp.update_consolidation_stage!(find_stage(socket, id), %{sla_days: positive_days(days)},
      actor: socket.assigns.current_user
    )

    {:noreply, reload_tracks(socket)}
  end

  def handle_event("toggle_requires_report", %{"id" => id}, socket) do
    stage = find_stage(socket, id)

    FollowUp.update_consolidation_stage!(stage, %{requires_report?: !stage.requires_report?},
      actor: socket.assigns.current_user
    )

    {:noreply, reload_tracks(socket)}
  end

  def handle_event("toggle_archive", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    stage = find_stage(socket, id)

    result =
      if stage.archived_at,
        do: FollowUp.unarchive_consolidation_stage(stage, actor: actor),
        else: FollowUp.destroy_consolidation_stage(stage, actor: actor)

    case result do
      {:ok, _} -> {:noreply, reload_tracks(socket)}
      {:error, _} -> {:noreply, put_flash(socket, :error, stage_error(stage))}
    end
  end

  def handle_event("set_kind", %{"stage_id" => id, "kind" => kind}, socket) do
    stage = find_stage(socket, id)

    case FollowUp.set_consolidation_stage_kind(stage, %{kind: kind},
           actor: socket.assigns.current_user
         ) do
      {:ok, _} ->
        {:noreply, reload_tracks(socket)}

      {:error, _} ->
        {:noreply,
         socket
         |> put_flash(:error, "Para cambiar la inicial, marca primero otra etapa como inicial.")
         |> load_track()}
    end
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

  # ── Tareas por paso ────────────────────────────────────────────────────

  def handle_event("create_task_template", %{"stage_id" => stage_id} = params, socket) do
    attrs = %{
      stage_id: stage_id,
      body: String.trim(params["body"] || ""),
      days: parse_days(params["days"]),
      assignee: if(params["assignee"] == "coordinator", do: :coordinator, else: :owner)
    }

    case FollowUp.create_stage_task_template(attrs, actor: socket.assigns.current_user) do
      {:ok, _template} -> {:noreply, socket |> bump_form() |> load_track()}
      {:error, _} -> {:noreply, put_flash(socket, :error, "Escribe qué hay que hacer.")}
    end
  end

  def handle_event("archive_task_template", %{"id" => id}, socket) do
    template = Enum.find(socket.assigns.task_templates, &(&1.id == id))
    FollowUp.destroy_stage_task_template!(template, actor: socket.assigns.current_user)
    {:noreply, load_track(socket)}
  end

  # ── Equipo ─────────────────────────────────────────────────────────────

  # `person` llega del <input list>: se resuelve por nombre exacto.
  def handle_event("add_member", %{"person" => person, "role" => role} = params, socket) do
    wanted = person |> String.trim() |> String.downcase()
    profile = Enum.find(socket.assigns.profiles, &(String.downcase(&1.name) == wanted))

    if profile do
      attrs = %{
        track_id: socket.assigns.track.id,
        profile_id: profile.id,
        role: String.to_existing_atom(role),
        scope_group_id: blank_to_nil(params["scope"])
      }

      case FollowUp.create_track_team_member(attrs, actor: socket.assigns.current_user) do
        {:ok, _member} ->
          {:noreply, socket |> bump_form() |> load_track() |> reload_tracks()}

        {:error, _} ->
          {:noreply,
           put_flash(socket, :error, "Esa persona ya está en el equipo con ese alcance.")}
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

  defp parse_days(value) do
    case Integer.parse(String.trim(value || "")) do
      {days, ""} when days >= 0 -> days
      _ -> 0
    end
  end

  # Templates of the route's active steps, in step order.
  defp task_templates(stages, actor) do
    stage_ids = stages |> Enum.reject(& &1.archived_at) |> MapSet.new(& &1.id)

    [actor: actor]
    |> FollowUp.list_all_stage_task_templates!()
    |> Enum.filter(&MapSet.member?(stage_ids, &1.stage_id))
  end

  # A blank or non-positive field clears the threshold.
  defp positive_days(value) do
    case Integer.parse(String.trim(value)) do
      {days, ""} when days > 0 -> days
      _ -> nil
    end
  end

  defp stage_error(%{kind: :initial}),
    do: "Es la etapa inicial: marca otra como inicial antes de archivarla."

  defp stage_error(_stage), do: "No se pudo archivar la etapa."

  defp find_stage(socket, id), do: Enum.find(socket.assigns.stages, &(&1.id == id))

  defp bump_form(socket), do: assign(socket, form_key: socket.assigns.form_key + 1)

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
    do:
      assign(socket,
        stages: [],
        reasons: [],
        team: [],
        criteria: [],
        sources: [],
        task_templates: []
      )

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
      task_templates: task_templates(stages, actor),
      team:
        FollowUp.list_track_team_members!(
          actor: actor,
          query: [filter: [track_id: track_id]],
          load: [:profile, :scope_group]
        ),
      groups: organization_groups(socket.assigns.track, actor)
    )
  end

  # Groups a team member can be scoped to: any group of the route's organization.
  defp organization_groups(nil, _actor), do: []

  defp organization_groups(track, actor) do
    SgAdmin.Groups.list_groups!(
      actor: actor,
      query: [filter: [organization_id: track.organization_id], sort: [name: :asc]]
    )
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp error_message(%{errors: [first | _]}), do: Exception.message(first)
  defp error_message(_), do: "No se pudo guardar."

  @impl true
  def render(%{track: nil} = assigns) do
    ~H"""
    <TrackList.track_list
      tracks={@tracks}
      seg={@seg}
      q={@q}
      creating_track?={@creating_track?}
      organization_id={@organization_id}
      flash={@flash}
      current_profile={@current_profile}
      admin_health={@admin_health}
    />
    """
  end

  def render(assigns) do
    ~H"""
    <TrackDetail.track_detail
      track={@track}
      tab={@tab}
      flash={@flash}
      current_profile={@current_profile}
      admin_health={@admin_health}
      stages={@stages}
      show_archived?={@show_archived?}
      form_key={@form_key}
      criteria={@criteria}
      criterion_kind={@criterion_kind}
      creating_criterion?={@creating_criterion?}
      events={@events}
      group_types={@group_types}
      criterion_kinds={@criterion_kinds}
      activity_kinds={@activity_kinds}
      reasons={@reasons}
      outcomes={@outcomes}
      sources={@sources}
      task_templates={@task_templates}
      team={@team}
      profiles={@profiles}
      groups={@groups}
      roles={@roles}
    />
    """
  end
end
