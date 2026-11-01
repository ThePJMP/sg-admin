defmodule SgAdminWeb.ConsolidationLive do
  @moduledoc """
  Tablero de consolidación (`/consolidation`) — `design_handoff_asistencia`
  ETAPA_9.md §5a y ETAPA_10.md §6b. Un selector de **ruta**
  (`FollowUpTrack`); las columnas son las etapas de esa ruta y las tarjetas
  son los `FollowUpCase` no cerrados. Qué casos ve cada quien lo decide la
  policy del caso (`ActorCanSeeCase`): su equipo de ruta, su subárbol o los
  que le tocan como responsable — el tablero no filtra alcance por su cuenta.

  Avanzar/retroceder usa `FollowUpCase.set_stage`, que deja la fila
  `:stage_change` en el timeline. Sin drag. Cerrar, devolver, reasignar y
  demás transiciones viven en `CaseLive`.

  "+ persona" crea un `Profile` roster-only como invitado (`kind: :guest`)
  en un grupo de la red y abre un caso en la primera etapa de la ruta —
  sin `Membership` la persona no aparecería en ningún lado.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.{Accounts, FollowUp, Groups}
  alias SgAdmin.FollowUp.{CaseAging, CaseExit, EligibleOwners}
  alias SgAdmin.Groups.Queries.GroupSubtree
  alias SgAdminWeb.Helpers.EsDate

  @filters [
    {"all", "Todas"},
    {"mine", "Míos"},
    {"unassigned", "Sin responsable"},
    {"closure_requested", "Cierre pendiente de aprobar"}
  ]
  @aging_filter {"aging", "Envejecidos"}
  @filter_keys Enum.map([@aging_filter | @filters], &elem(&1, 0))

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user
    profile = socket.assigns.current_profile

    scope_groups =
      Groups.list_groups_led_by!(actor: actor, query: [filter: [leaders: [id: profile.id]]])

    {:ok,
     assign(socket,
       page_title: "Casos",
       scope_groups: scope_groups,
       network_groups: scope_groups |> GroupSubtree.groups() |> Enum.sort_by(& &1.name),
       tracks: FollowUp.list_follow_up_tracks!(actor: actor),
       can_capture?: can_capture?(actor, profile),
       selected: MapSet.new(),
       closing: nil,
       adding?: false
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filter = if params["filter"] in @filter_keys, do: params["filter"], else: "all"

    track =
      Enum.find(socket.assigns.tracks, &(&1.id == params["track"])) ||
        default_track(socket.assigns.tracks, socket.assigns.current_user)

    stages =
      if track,
        do: FollowUp.list_track_stages!(track.id, actor: socket.assigns.current_user),
        else: []

    {:noreply,
     socket
     |> assign(filter: filter, track: track, stages: stages, mobile_stage: nil)
     |> load_board()}
  end

  @impl true
  def handle_event("filter", %{"filter" => filter}, socket) do
    {:noreply, push_patch(socket, to: board_path(socket.assigns.track, filter))}
  end

  # Mobile shows one stage at a time (chips) instead of a sideways scroll.
  def handle_event("pick_stage", %{"stage" => stage_id}, socket) do
    {:noreply, assign(socket, mobile_stage: stage_id)}
  end

  def handle_event("select_track", %{"track" => track_id}, socket) do
    {:noreply, push_patch(socket, to: board_path(%{id: track_id}, socket.assigns.filter))}
  end

  def handle_event("move", %{"id" => case_id, "to" => stage_id}, socket) do
    actor = socket.assigns.current_user
    stage = Enum.find(socket.assigns.stages, &(&1.id == stage_id))

    with %{} = follow_up <- Enum.find(socket.assigns.cases, &(&1.id == case_id)),
         false <- exit_stage?(stage),
         {:ok, _case} <- FollowUp.set_case_stage(follow_up, %{stage_id: stage_id}, actor: actor) do
      {:noreply, load_board(socket)}
    else
      # An exit stage ends the case: ask for the reason first (see `close_into_stage`).
      true -> {:noreply, assign(socket, closing: %{case_id: case_id, stage_id: stage_id})}
      _ -> {:noreply, put_flash(socket, :error, "No se pudo mover este seguimiento.")}
    end
  end

  def handle_event("cancel_closing", _params, socket),
    do: {:noreply, assign(socket, closing: nil)}

  def handle_event(
        "close_into_stage",
        %{"case_id" => case_id, "stage_id" => stage_id} = params,
        socket
      ) do
    attrs = %{
      closure_reason_id: blank_to_nil(params["closure_reason_id"]),
      closure_note: blank_to_nil(String.trim(params["closure_note"] || ""))
    }

    with %{} = follow_up <- Enum.find(socket.assigns.cases, &(&1.id == case_id)),
         %{} = stage <- Enum.find(socket.assigns.stages, &(&1.id == stage_id)),
         {:ok, _case} <- CaseExit.move(follow_up, stage, attrs, socket.assigns.current_user) do
      {:noreply,
       socket
       |> assign(closing: nil)
       |> put_flash(
         :info,
         closing_flash(stage, MapSet.member?(socket.assigns.coordinated, case_id))
       )
       |> load_board()}
    else
      {:error, error} -> {:noreply, put_flash(socket, :error, exit_error(error))}
      _ -> {:noreply, put_flash(socket, :error, "No se pudo cerrar este seguimiento.")}
    end
  end

  def handle_event("assign", %{"case_id" => case_id, "owner_id" => owner_id}, socket)
      when owner_id != "" do
    case assign_owner(socket, case_id, owner_id) do
      :ok -> {:noreply, socket |> load_board() |> put_flash(:info, "Responsable asignado.")}
      :error -> {:noreply, put_flash(socket, :error, "No se pudo asignar el responsable.")}
    end
  end

  def handle_event("assign", _params, socket), do: {:noreply, socket}

  def handle_event("toggle_select", %{"id" => case_id}, socket) do
    selected = socket.assigns.selected

    selected =
      if MapSet.member?(selected, case_id),
        do: MapSet.delete(selected, case_id),
        else: MapSet.put(selected, case_id)

    {:noreply, assign(socket, selected: selected)}
  end

  def handle_event("bulk_assign", %{"owner_id" => owner_id}, socket) when owner_id != "" do
    results = Enum.map(socket.assigns.selected, &assign_owner(socket, &1, owner_id))
    done = Enum.count(results, &(&1 == :ok))
    failed = length(results) - done

    socket =
      socket
      |> assign(selected: MapSet.new())
      |> put_flash(
        (failed == 0 && :info) || :error,
        "#{done} #{(done == 1 && "seguimiento asignado") || "seguimientos asignados"}" <>
          ((failed > 0 && ", #{failed} con error") || "") <> "."
      )

    {:noreply, load_board(socket)}
  end

  def handle_event("bulk_assign", _params, socket) do
    {:noreply, put_flash(socket, :error, "Elige a quién asignar.")}
  end

  def handle_event("toggle_add", _params, socket) do
    {:noreply, assign(socket, adding?: !socket.assigns.adding?)}
  end

  def handle_event("add_person", %{"name" => name, "group_id" => group_id}, socket) do
    case {String.trim(name), socket.assigns.stages} do
      {"", _} ->
        {:noreply, put_flash(socket, :error, "Escribe el nombre de la persona.")}

      {_, []} ->
        {:noreply, put_flash(socket, :error, "Todavía no hay pasos de seguimiento.")}

      {trimmed, [_ | _] = stages} ->
        initial_stage = SgAdmin.FollowUp.ConsolidationStage.initial(stages)

        case add_person(trimmed, group_id, socket.assigns.track, socket.assigns.current_user) do
          {:ok, _profile} ->
            {:noreply,
             socket
             |> assign(adding?: false)
             |> put_flash(:info, "#{trimmed} agregado a «#{initial_stage.name}».")
             |> load_board()}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "No se pudo agregar a la persona.")}
        end
    end
  end

  defp add_person(name, group_id, track, actor) do
    {first_name, last_name} =
      case String.split(name, " ", parts: 2) do
        [first] -> {first, nil}
        [first, rest] -> {first, rest}
      end

    Ash.transact(
      [SgAdmin.Accounts.Profile, SgAdmin.Groups.Membership, SgAdmin.FollowUp.FollowUpCase],
      fn ->
        with {:ok, profile} <-
               Accounts.create_roster_member(
                 %{first_name: first_name, paternal_last_name: last_name},
                 actor: actor
               ),
             {:ok, _membership} <-
               Groups.create_membership(
                 %{profile_id: profile.id, group_id: group_id, kind: :guest},
                 actor: actor
               ),
             {:ok, _case} <-
               FollowUp.open_follow_up_case(%{profile_id: profile.id, track_id: track.id},
                 actor: actor
               ) do
          profile
        end
      end
    )
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp closing_flash(%{kind: :lost}, _coordinated?), do: "Seguimiento dado por perdido."
  defp closing_flash(_stage, true), do: "Seguimiento resuelto y cerrado."
  defp closing_flash(_stage, false), do: "Cierre propuesto: la coordinación lo revisará."

  defp exit_error(error) when is_binary(error), do: error
  defp exit_error(error), do: Exception.message(error)

  defp assign_owner(socket, case_id, owner_id) do
    with %{} = follow_up <- Enum.find(socket.assigns.cases, &(&1.id == case_id)),
         {:ok, _case} <-
           FollowUp.assign_case_owner(follow_up, %{owner_id: owner_id},
             actor: socket.assigns.current_user
           ) do
      :ok
    else
      _ -> :error
    end
  end

  defp can_capture?(%{admin: true}, _profile), do: true

  defp can_capture?(_actor, profile) do
    FollowUp.on_any_track_team?(profile.id, authorize?: false)
  end

  defp coordinator?(%{admin: true}, _profile, _track), do: true
  defp coordinator?(_actor, _profile, nil), do: false

  defp coordinator?(_actor, profile, track) do
    FollowUp.track_coordinator?(track.id, profile.id, authorize?: false)
  end

  defp load_board(%{assigns: %{track: nil}} = socket),
    do:
      assign(socket,
        cases: [],
        by_stage: %{},
        progress: %{},
        last_activity: %{},
        aging: %{},
        aging_enabled?: false,
        coordinator?: false,
        coordinated: MapSet.new(),
        closed_by_stage: %{},
        reasons: [],
        leaders: []
      )

  defp load_board(socket) do
    actor = socket.assigns.current_user
    me = socket.assigns.current_profile.id
    track_id = socket.assigns.track.id

    cases =
      FollowUp.list_open_follow_up_cases!(
        actor: actor,
        query: [filter: [track_id: track_id]],
        load: [:owner, :suggested_owner, profile: [memberships: [:group]]]
      )
      |> Enum.sort_by(& &1.opened_at, {:asc, DateTime})

    last_activity = CaseAging.last_activity_by_profile(Enum.map(cases, & &1.profile_id))
    aging = CaseAging.evaluate(cases, last_activity: last_activity)
    cases = Enum.filter(cases, &matches_filter?(&1, socket.assigns.filter, me, aging))

    coordinator? = coordinator?(actor, socket.assigns.current_profile, socket.assigns.track)

    # Cases that ended in an exit stage in the last 30 days stay visible there.
    exit_ids = for s <- socket.assigns.stages, CaseExit.exit_kind?(s.kind), do: s.id
    cutoff = DateTime.add(DateTime.utc_now(), -30 * 86_400, :second)

    closed =
      if exit_ids == [] do
        []
      else
        FollowUp.list_follow_up_cases!(
          actor: actor,
          query: [
            filter: [
              track_id: track_id,
              status: :closed,
              stage_id: [in: exit_ids],
              closed_at: [greater_than_or_equal: cutoff]
            ],
            sort: [closed_at: :desc]
          ],
          load: [:profile, :closure_reason]
        )
      end

    # Per card, not per route: a network's coordinator only gets the assignment
    # controls on the cases whose person their scope covers.
    coordinated =
      if actor.admin,
        do: MapSet.new(cases, & &1.id),
        else:
          SgAdmin.FollowUp.TeamScope.coordinated_case_ids(
            socket.assigns.current_profile.id,
            cases
          )

    assign(socket,
      cases: cases,
      coordinator?: coordinator?,
      coordinated: coordinated,
      leaders:
        if(coordinator?,
          do: EligibleOwners.list(track_id: socket.assigns.track.id),
          else: []
        ),
      selected: MapSet.intersection(socket.assigns.selected, coordinated),
      by_stage: Enum.group_by(cases, & &1.stage_id),
      closed_by_stage: Enum.group_by(closed, & &1.stage_id),
      reasons: FollowUp.list_closure_reasons!(track_id, actor: actor),
      progress: requirements_progress(cases),
      last_activity: last_activity,
      aging: aging,
      aging_enabled?: aging_enabled?(socket.assigns.track, socket.assigns.stages)
    )
  end

  # Sin `?track=`, abre la primera ruta donde el actor tiene casos a la vista
  # (su trabajo); si no hay ninguno, la primera que ya tenga etapas.
  defp default_track(tracks, actor) do
    with_cases =
      [actor: actor]
      |> FollowUp.list_open_follow_up_cases!()
      |> MapSet.new(& &1.track_id)

    Enum.find(tracks, &MapSet.member?(with_cases, &1.id)) ||
      Enum.find(tracks, &(FollowUp.list_track_stages!(&1.id, actor: actor) != [])) ||
      List.first(tracks)
  end

  # `case_id => {met, total}` over the required criteria; cases of a track
  # with no criteria get no entry (no chip). One batched evaluation.
  defp requirements_progress(cases) do
    cases
    |> SgAdmin.FollowUp.CaseCriteria.evaluate_many()
    |> Enum.map(fn {id, results} ->
      {id, SgAdmin.FollowUp.CaseCriteria.required_progress(results)}
    end)
    |> Enum.reject(fn {_id, {_met, total}} -> total == 0 end)
    |> Map.new()
  end

  defp board_path(track, "all"), do: ~p"/consolidation?#{track_params(track)}"

  defp board_path(track, filter),
    do: ~p"/consolidation?#{track_params(track) ++ [filter: filter]}"

  defp track_params(nil), do: []
  defp track_params(track), do: [track: track.id]

  defp matches_filter?(_case, "all", _me, _aging), do: true
  defp matches_filter?(follow_up, "mine", me, _aging), do: follow_up.owner_id == me
  defp matches_filter?(follow_up, "unassigned", _me, _aging), do: is_nil(follow_up.owner_id)

  defp matches_filter?(follow_up, "closure_requested", _me, _aging),
    do: follow_up.status == :closure_requested

  defp matches_filter?(follow_up, "aging", _me, aging), do: aging[follow_up.id].aged?

  # The «Envejecidos» filter only means something once the route or a step
  # sets a threshold; otherwise it would always be empty.
  defp aging_enabled?(nil, _stages), do: false

  defp aging_enabled?(track, stages),
    do: not is_nil(track.aging_days) or Enum.any?(stages, &(not is_nil(&1.sla_days)))

  defp group_name(%{profile: %{memberships: memberships}}) do
    memberships
    |> Enum.filter(&(&1.active and &1.approval_status == :approved))
    |> Enum.map(& &1.group.name)
    |> Enum.sort()
    |> List.first()
  end

  # --- rendering helpers ---------------------------------------------

  defp filters(true), do: @filters ++ [@aging_filter]
  defp filters(false), do: @filters

  # Board moves. Exit stages (`:done` / `:lost`) are where a case ends up, not
  # steps to walk through: from them there is no «Avanzar» and going back lands
  # on the previous working stage; «Perdido» is its own action, not a step past «Resuelto».
  defp exit_stage?(nil), do: false
  defp exit_stage?(stage), do: CaseExit.exit_kind?(stage.kind)

  # Open + recently closed, so «Resuelto · 3» matches what the column shows.
  defp stage_count(by_stage, closed_by_stage, stage) do
    length(Map.get(by_stage, stage.id, [])) + length(Map.get(closed_by_stage, stage.id, []))
  end

  # Reasons that make sense for the exit stage: success for done, lost for lost; «otro» for both.
  defp reason_options(reasons, :done),
    do: Enum.filter(reasons, &(&1.outcome in [:success, :other]))

  defp reason_options(reasons, :lost), do: Enum.filter(reasons, &(&1.outcome in [:lost, :other]))

  defp prev_stage(stages, stage) do
    stages
    |> Enum.take_while(&(&1.id != stage.id))
    |> Enum.reverse()
    |> Enum.find(&(not exit_stage?(&1)))
  end

  defp next_stage(stages, stage) do
    if exit_stage?(stage) do
      nil
    else
      stages
      |> Enum.drop_while(&(&1.id != stage.id))
      |> Enum.drop(1)
      |> Enum.find(&(&1.kind != :lost))
    end
  end

  defp lost_stage(stages, stage),
    do: if(not exit_stage?(stage), do: Enum.find(stages, &(&1.kind == :lost)))

  defp initials(name) do
    name
    |> String.split(" ", trim: true)
    |> Enum.take(2)
    |> Enum.map_join(&String.first/1)
    |> String.upcase()
  end

  defp last_activity_label(nil), do: "Sin contacto registrado"

  defp last_activity_label(%DateTime{} = at),
    do: "Último contacto: #{EsDate.short(SgAdmin.LocalDate.from_utc(at))}"

  # Stage shown on mobile: the picked one, else the first stage with someone.
  defp shown_stage_id(%{stages: []}), do: nil

  defp shown_stage_id(%{stages: stages, by_stage: by_stage, mobile_stage: picked}) do
    cond do
      Enum.any?(stages, &(&1.id == picked)) -> picked
      stage = Enum.find(stages, &(Map.get(by_stage, &1.id, []) != [])) -> stage.id
      true -> hd(stages).id
    end
  end

  @impl true
  def render(assigns) do
    assigns = assign(assigns, :shown_stage_id, shown_stage_id(assigns))

    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title="Casos"
      crumb={"#{length(@cases)} #{(length(@cases) == 1 && "caso abierto") || "casos abiertos"}"}
      active={:consolidation}
    >
      <:controls>
        <form :if={length(@tracks) > 1} phx-change="select_track" id="track-form">
          <select aria-label="Proceso" name="track" class="select select-sm rounded-[7px]">
            <option :for={t <- @tracks} value={t.id} selected={@track && @track.id == t.id}>
              {t.name}
            </option>
          </select>
        </form>
        <div class="flex gap-0.5 overflow-x-auto rounded-[7px] border border-base-300 bg-base-200 p-0.5">
          <button
            :for={{key, label} <- filters(@aging_enabled?)}
            type="button"
            phx-click="filter"
            phx-value-filter={key}
            class={[
              "whitespace-nowrap rounded-[5px] px-3 py-1.5 text-xs transition-colors lg:px-2.5 lg:py-1",
              (@filter == key && "bg-base-100 font-semibold shadow-sm") ||
                "font-medium text-base-content/70"
            ]}
          >
            {label}
          </button>
        </div>
        <.link
          :if={@track}
          navigate={~p"/consolidation/metrics?track=#{@track.id}"}
          class="btn btn-outline btn-sm"
        >
          Métricas
        </.link>
        <.link
          :if={@track && @track.report_weekday}
          navigate={~p"/consolidation/reports?track=#{@track.id}"}
          class="btn btn-outline btn-sm"
        >
          Reportes de la semana
        </.link>
        <.link
          :if={@can_capture?}
          navigate={~p"/consolidation/capture"}
          class="btn btn-outline btn-sm"
        >
          Registrar nuevo seguimiento
        </.link>
        <button
          :if={@stages != [] and @network_groups != [] and @track}
          type="button"
          phx-click="toggle_add"
          class="btn btn-primary btn-sm"
        >
          + persona
        </button>
      </:controls>

      <Layouts.people_cases_segment active={:cases} />

      <form
        :if={@adding?}
        id="add-consolidation-person"
        phx-submit="add_person"
        class="mb-4 flex flex-wrap items-end gap-3 rounded-lg border border-base-300 bg-base-100 p-4"
      >
        <label class="flex min-w-48 flex-1 flex-col gap-1.5">
          <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
            Nombre
          </span>
          <input
            type="text"
            name="name"
            autocomplete="off"
            placeholder="Nombre y apellido"
            class="h-9 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
          />
        </label>
        <label class="flex flex-col gap-1.5">
          <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
            Grupo
          </span>
          <select aria-label="Grupo" name="group_id" class="select select-sm rounded-[7px]">
            <option :for={group <- @network_groups} value={group.id}>{group.name}</option>
          </select>
        </label>
        <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
        <button type="button" phx-click="toggle_add" class="btn btn-ghost btn-sm">Cancelar</button>
        <p class="basis-full text-xs text-base-content/70">
          Entra como invitado del grupo, en el paso «{SgAdmin.FollowUp.ConsolidationStage.initial(
            @stages
          ).name}».
        </p>
      </form>

      <div
        :if={@stages == []}
        class="rounded-lg border border-base-300 bg-base-100 px-4 py-8 text-center text-sm text-base-content/70"
      >
        {if @track,
          do: "Este proceso todavía no tiene pasos.",
          else: "Todavía no hay procesos de seguimiento."}
        <span :if={@current_profile.admin}>
          <.link navigate={~p"/admin/consolidation"} class="link link-primary">
            Configúralas en administración.
          </.link>
        </span>
        <span :if={!@current_profile.admin}>Pídele a un administrador que las configure.</span>
      </div>

      <form
        :if={@coordinator? and MapSet.size(@selected) > 0}
        id="bulk-assign"
        phx-submit="bulk_assign"
        class="mb-3 flex flex-wrap items-center gap-3 rounded-lg border border-primary/40 bg-primary/5 p-3"
      >
        <span class="text-sm font-semibold">
          {MapSet.size(@selected)} {(MapSet.size(@selected) == 1 && "seleccionado") || "seleccionados"}
        </span>
        <select aria-label="Asignar a" name="owner_id" class="select select-sm rounded-[7px]">
          <option value="">Asignar a…</option>
          <option :for={l <- @leaders} value={l.id}>{l.label}</option>
        </select>
        <button type="submit" class="btn btn-primary btn-sm">Asignar</button>
      </form>

      <div
        :if={@stages != []}
        id="stage-chips"
        class="mb-3 flex gap-2 overflow-x-auto pb-1 lg:hidden"
      >
        <button
          :for={stage <- @stages}
          type="button"
          phx-click="pick_stage"
          phx-value-stage={stage.id}
          aria-pressed={to_string(stage.id == @shown_stage_id)}
          class={[
            "whitespace-nowrap rounded-full border px-3 py-1.5 text-[13px] font-semibold",
            (stage.id == @shown_stage_id && "border-primary bg-primary text-primary-content") ||
              "border-base-300 bg-base-100 text-base-content/80"
          ]}
        >
          {stage.name} · {stage_count(@by_stage, @closed_by_stage, stage)}
        </button>
      </div>

      <div
        :if={@stages != []}
        class="flex gap-3 pb-2 lg:-mx-0 lg:snap-x lg:overflow-x-auto"
      >
        <section
          :for={stage <- @stages}
          id={"stage-column-#{stage.id}"}
          class={[
            "w-full flex-none snap-start flex-col rounded-lg border border-base-300 bg-base-100 lg:flex lg:w-[260px]",
            (stage.id == @shown_stage_id && "flex") || "hidden"
          ]}
        >
          <header class="flex items-center justify-between border-b border-base-200 px-3 py-2.5">
            <h2 class="text-[13px] font-semibold">{stage.name}</h2>
            <span class="rounded-full bg-base-200 px-2 py-0.5 text-[11px] font-semibold tabular-nums">
              {stage_count(@by_stage, @closed_by_stage, stage)}
            </span>
          </header>

          <div class="flex flex-col gap-2 p-2">
            <article
              :for={follow_up <- Map.get(@by_stage, stage.id, [])}
              id={"card-#{follow_up.id}"}
              class="rounded-[7px] border border-base-200 bg-base-100 p-2.5 shadow-sm"
            >
              <div class="flex items-start justify-between gap-2">
                <input
                  :if={MapSet.member?(@coordinated, follow_up.id) and is_nil(follow_up.owner_id)}
                  type="checkbox"
                  aria-label={"Seleccionar a #{follow_up.profile.name}"}
                  checked={MapSet.member?(@selected, follow_up.id)}
                  phx-click="toggle_select"
                  phx-value-id={follow_up.id}
                  class="checkbox checkbox-xs mt-0.5"
                />
                <div class="min-w-0 flex-1">
                  <.link
                    navigate={~p"/consolidation/cases/#{follow_up.id}"}
                    class="block truncate text-[13px] font-semibold hover:text-primary"
                  >
                    {follow_up.profile.name}
                  </.link>
                  <div class="truncate text-[11px] text-base-content/70">{group_name(follow_up)}</div>
                </div>
                <span
                  :if={follow_up.owner}
                  title={"Responsable: #{follow_up.owner.name}"}
                  class="flex size-6 flex-none items-center justify-center rounded-full bg-secondary/20 text-[10px] font-bold text-secondary"
                >
                  {initials(follow_up.owner.name)}
                </span>
                <span
                  :if={!follow_up.owner}
                  class="flex-none rounded-full bg-[#fff2ef] px-1.5 py-0.5 text-[10px] font-semibold text-[#7c1405]"
                >
                  Sin responsable
                </span>
              </div>
              <div class="mt-1.5 text-[11px] text-base-content/70">
                {last_activity_label(@last_activity[follow_up.profile_id])}
              </div>
              <div
                :if={@aging[follow_up.id].aged?}
                id={"aged-#{follow_up.id}"}
                class="mt-1 flex flex-wrap gap-1"
              >
                <span
                  :if={@aging[follow_up.id].aging?}
                  class="rounded-full bg-[#fff2ef] px-1.5 py-0.5 text-[10px] font-semibold text-[#7c1405]"
                >
                  Sin contacto hace {@aging[follow_up.id].idle_days} días
                </span>
                <span
                  :if={@aging[follow_up.id].over_sla?}
                  class="rounded-full bg-[#fff2ef] px-1.5 py-0.5 text-[10px] font-semibold text-[#7c1405]"
                >
                  Pasó el plazo del paso ({@aging[follow_up.id].stage_days} días)
                </span>
              </div>
              <div
                :if={@progress[follow_up.id]}
                id={"progress-#{follow_up.id}"}
                class="mt-1 text-[11px] text-base-content/70"
              >
                Requisitos: {elem(@progress[follow_up.id], 0)}/{elem(@progress[follow_up.id], 1)}
              </div>
              <div
                :if={follow_up.suggested_owner && is_nil(follow_up.owner_id)}
                class="mt-1 text-[11px] text-base-content/70"
              >
                Sugerido: {follow_up.suggested_owner.name}
              </div>
              <form
                :if={MapSet.member?(@coordinated, follow_up.id) and is_nil(follow_up.owner_id)}
                id={"assign-#{follow_up.id}"}
                phx-change="assign"
                class="mt-2"
              >
                <input type="hidden" name="case_id" value={follow_up.id} />
                <select
                  name="owner_id"
                  aria-label={"Asignar a #{follow_up.profile.name}"}
                  class="select select-xs w-full rounded-[7px]"
                >
                  <option value="">Asignar a…</option>
                  <option :for={l <- @leaders} value={l.id}>{l.label}</option>
                </select>
              </form>
              <div
                :if={follow_up.status == :closure_requested}
                class="mt-1 inline-block rounded-full bg-warning/20 px-1.5 py-0.5 text-[10px] font-semibold"
              >
                Cierre pendiente de aprobar
              </div>
              <form
                :if={@closing && @closing.case_id == follow_up.id}
                id={"closing-#{follow_up.id}"}
                phx-submit="close_into_stage"
                class="mt-2 flex flex-col gap-2 rounded-[7px] border border-base-300 bg-base-200/40 p-2"
              >
                <% target = Enum.find(@stages, &(&1.id == @closing.stage_id)) %>
                <input type="hidden" name="case_id" value={follow_up.id} />
                <input type="hidden" name="stage_id" value={@closing.stage_id} />
                <p class="text-xs font-semibold">Pasar a «{target.name}»</p>
                <%= if MapSet.member?(@coordinated, follow_up.id) do %>
                  <select
                    name="closure_reason_id"
                    aria-label="Motivo de cierre"
                    class="select select-xs rounded-[7px]"
                  >
                    <option value="">Motivo…</option>
                    <option :for={r <- reason_options(@reasons, target.kind)} value={r.id}>
                      {r.name}
                    </option>
                  </select>
                  <textarea
                    name="closure_note"
                    rows="2"
                    placeholder={
                      (target.kind == :lost && "Nota (obligatoria al dar por perdido)") ||
                        "Nota (opcional)"
                    }
                    class="textarea textarea-xs rounded-[7px]"
                  ></textarea>
                <% else %>
                  <p class="text-[11px] text-base-content/70">
                    Se enviará a la coordinación para que apruebe el cierre.
                  </p>
                <% end %>
                <div class="flex justify-end gap-1">
                  <button type="button" phx-click="cancel_closing" class="btn btn-ghost btn-xs">
                    Cancelar
                  </button>
                  <button type="submit" class="btn btn-primary btn-xs">
                    {(MapSet.member?(@coordinated, follow_up.id) && "Cerrar") || "Proponer cierre"}
                  </button>
                </div>
              </form>
              <div
                :if={!(@closing && @closing.case_id == follow_up.id)}
                class="mt-2 flex justify-between gap-2"
              >
                <% prev = prev_stage(@stages, stage) %>
                <% next = next_stage(@stages, stage) %>
                <% lost = MapSet.member?(@coordinated, follow_up.id) && lost_stage(@stages, stage) %>
                <button
                  :if={prev}
                  type="button"
                  phx-click="move"
                  phx-value-id={follow_up.id}
                  phx-value-to={prev.id}
                  title={"Regresar a «#{prev.name}»"}
                  class="btn btn-ghost btn-xs"
                >
                  <.icon name="hero-arrow-left" class="size-3.5" /> Retroceder
                </button>
                <span :if={!prev}></span>
                <div class="flex gap-1">
                  <button
                    :if={lost}
                    type="button"
                    phx-click="move"
                    phx-value-id={follow_up.id}
                    phx-value-to={lost.id}
                    title={"Pasar a «#{lost.name}»"}
                    class="btn btn-ghost btn-xs text-base-content/70"
                  >
                    {lost.name}
                  </button>
                  <button
                    :if={next}
                    type="button"
                    phx-click="move"
                    phx-value-id={follow_up.id}
                    phx-value-to={next.id}
                    title={"Avanzar a «#{next.name}»"}
                    class="btn btn-ghost btn-xs"
                  >
                    Avanzar <.icon name="hero-arrow-right" class="size-3.5" />
                  </button>
                </div>
              </div>
            </article>
            <article
              :for={closed <- Map.get(@closed_by_stage, stage.id, [])}
              id={"closed-#{closed.id}"}
              class="rounded-[7px] border border-base-200 bg-base-200/40 p-2.5 opacity-80"
            >
              <.link
                navigate={~p"/consolidation/cases/#{closed.id}"}
                class="block truncate text-[13px] font-semibold hover:text-primary"
              >
                {closed.profile.name}
              </.link>
              <div class="text-[11px] text-base-content/70">
                Cerrado {EsDate.short(SgAdmin.LocalDate.from_utc(closed.closed_at))}
                <span :if={closed.closure_reason}>· {closed.closure_reason.name}</span>
              </div>
            </article>
            <p
              :if={
                Map.get(@by_stage, stage.id, []) == [] and
                  Map.get(@closed_by_stage, stage.id, []) == []
              }
              class="px-1 py-4 text-center text-xs text-base-content/70"
            >
              Nadie en este paso.
            </p>
          </div>
        </section>
      </div>
    </Layouts.dashboard>
    """
  end
end
