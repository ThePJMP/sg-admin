defmodule SgAdminWeb.ConsolidacionLive do
  @moduledoc """
  Tablero de consolidación (`/consolidacion`) — `design_handoff_asistencia`
  ETAPA_9.md §5a, 9a. Columnas = `ConsolidationStage` activas por
  `position`; tarjetas = personas del subárbol del actor con
  `consolidation_stage_id` en esa etapa. El alcance es el mismo que
  `PersonasLive` (`NetworkPeople.list/3` con el segmento `"consolidacion"`),
  así que el tablero nunca muestra a alguien que Personas no mostraría.

  Avanzar/retroceder usa `Profile.set_consolidation_stage`, que deja la fila
  `:stage_change` en el timeline. Sin drag en 9a.

  "+ persona" crea un `Profile` roster-only como invitado (`kind: :guest`)
  en un grupo de la red y lo pone en la primera etapa — mismo criterio que
  el alta pública: sin `Membership` la persona no aparecería en ningún lado.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.{Accounts, Groups}
  alias SgAdmin.Groups.NetworkPeople
  alias SgAdmin.Groups.Queries.GroupSubtree
  alias SgAdminWeb.Helpers.EsDate

  @filters [{"todas", "Todas"}, {"mios", "Míos"}, {"sin_responsable", "Sin responsable"}]
  @filter_keys Enum.map(@filters, &elem(&1, 0))

  # Filas de sistema: no cuentan como "última actividad" con la persona.
  @system_kinds [:handoff, :stage_change]

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user
    profile = socket.assigns.current_profile

    scope_groups =
      Groups.list_groups_led_by!(actor: actor, query: [filter: [leaders: [id: profile.id]]])

    {:ok,
     assign(socket,
       page_title: "Consolidación",
       scope_groups: scope_groups,
       network_groups: scope_groups |> GroupSubtree.groups() |> Enum.sort_by(& &1.name),
       stages: Groups.list_consolidation_stages!(actor: actor),
       adding?: false
     )}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    filter = if params["filtro"] in @filter_keys, do: params["filtro"], else: "todas"
    {:noreply, socket |> assign(filter: filter) |> load_board()}
  end

  @impl true
  def handle_event("filter", %{"filtro" => filtro}, socket) do
    path = if filtro == "todas", do: ~p"/consolidacion", else: ~p"/consolidacion?filtro=#{filtro}"
    {:noreply, push_patch(socket, to: path)}
  end

  def handle_event("move", %{"id" => profile_id, "to" => stage_id}, socket) do
    actor = socket.assigns.current_user

    with %{profile: profile} <- Enum.find(socket.assigns.people, &(&1.profile.id == profile_id)),
         {:ok, _profile} <-
           Accounts.set_consolidation_stage(profile, %{consolidation_stage_id: stage_id},
             actor: actor
           ) do
      {:noreply, load_board(socket)}
    else
      _ -> {:noreply, put_flash(socket, :error, "No se pudo mover a esta persona.")}
    end
  end

  def handle_event("toggle_add", _params, socket) do
    {:noreply, assign(socket, adding?: !socket.assigns.adding?)}
  end

  def handle_event("add_person", %{"name" => name, "group_id" => group_id}, socket) do
    case {String.trim(name), socket.assigns.stages} do
      {"", _} ->
        {:noreply, put_flash(socket, :error, "Escribe el nombre de la persona.")}

      {_, []} ->
        {:noreply, put_flash(socket, :error, "Todavía no hay etapas de consolidación.")}

      {trimmed, [first_stage | _]} ->
        case add_person(trimmed, group_id, first_stage, socket.assigns.current_user) do
          {:ok, _profile} ->
            {:noreply,
             socket
             |> assign(adding?: false)
             |> put_flash(:info, "#{trimmed} agregado a «#{first_stage.name}».")
             |> load_board()}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "No se pudo agregar a la persona.")}
        end
    end
  end

  defp add_person(name, group_id, stage, actor) do
    {first_name, last_name} =
      case String.split(name, " ", parts: 2) do
        [first] -> {first, nil}
        [first, rest] -> {first, rest}
      end

    Ash.transact([SgAdmin.Accounts.Profile, SgAdmin.Groups.Membership], fn ->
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
           {:ok, profile} <-
             Accounts.set_consolidation_stage(profile, %{consolidation_stage_id: stage.id},
               actor: actor
             ) do
        profile
      end
    end)
  end

  defp load_board(socket) do
    actor = socket.assigns.current_user
    me = socket.assigns.current_profile.id

    people =
      socket.assigns.scope_groups
      |> NetworkPeople.list(actor, filter: "consolidacion")
      |> Enum.filter(&owner_matches?(&1.profile, socket.assigns.filter, me))

    last_activity = last_activity_by_profile(Enum.map(people, & &1.profile.id))

    assign(socket,
      people: people,
      by_stage: Enum.group_by(people, & &1.profile.consolidation_stage_id),
      last_activity: last_activity
    )
  end

  defp owner_matches?(_profile, "todas", _me), do: true
  defp owner_matches?(profile, "mios", me), do: profile.follow_up_owner_id == me
  defp owner_matches?(profile, "sin_responsable", _me), do: is_nil(profile.follow_up_owner_id)

  defp last_activity_by_profile([]), do: %{}

  defp last_activity_by_profile(profile_ids) do
    SgAdmin.Groups.Activity
    |> Ash.Query.filter(profile_id in ^profile_ids and kind not in ^@system_kinds)
    |> Ash.Query.select([:profile_id, :inserted_at])
    |> Ash.read!(authorize?: false)
    |> Enum.group_by(& &1.profile_id, & &1.inserted_at)
    |> Map.new(fn {id, dates} -> {id, Enum.max(dates, DateTime)} end)
  end

  # --- rendering helpers ---------------------------------------------

  defp filters, do: @filters

  defp neighbor(stages, stage_id, offset) do
    index = Enum.find_index(stages, &(&1.id == stage_id))
    target = index + offset
    if target >= 0, do: Enum.at(stages, target)
  end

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

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title="Consolidación"
      crumb={"#{length(@people)} #{(length(@people) == 1 && "persona") || "personas"} en el embudo"}
      active={:consolidation}
      back={~p"/personas"}
    >
      <:controls>
        <div class="flex gap-0.5 overflow-x-auto rounded-[7px] border border-base-300 bg-base-200 p-0.5">
          <button
            :for={{key, label} <- filters()}
            type="button"
            phx-click="filter"
            phx-value-filtro={key}
            class={[
              "whitespace-nowrap rounded-[5px] px-3 py-1.5 text-xs transition-colors lg:px-2.5 lg:py-1",
              (@filter == key && "bg-base-100 font-semibold shadow-sm") ||
                "font-medium text-base-content/70"
            ]}
          >
            {label}
          </button>
        </div>
        <button
          :if={@stages != [] and @network_groups != []}
          type="button"
          phx-click="toggle_add"
          class="btn btn-primary btn-sm"
        >
          + persona
        </button>
      </:controls>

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
          Entra como invitado del grupo, en la etapa «{hd(@stages).name}».
        </p>
      </form>

      <div
        :if={@stages == []}
        class="rounded-lg border border-base-300 bg-base-100 px-4 py-8 text-center text-sm text-base-content/70"
      >
        Todavía no hay etapas de consolidación.
        <span :if={@current_profile.admin}>
          <.link navigate={~p"/admin/consolidacion"} class="link link-primary">
            Configúralas en administración.
          </.link>
        </span>
        <span :if={!@current_profile.admin}>Pídele a un administrador que las configure.</span>
      </div>

      <div
        :if={@stages != []}
        class="-mx-4 flex snap-x gap-3 overflow-x-auto px-4 pb-2 lg:mx-0 lg:px-0"
      >
        <section
          :for={stage <- @stages}
          id={"stage-column-#{stage.id}"}
          class="flex w-[78vw] max-w-[300px] flex-none snap-start flex-col rounded-lg border border-base-300 bg-base-100 lg:w-[260px]"
        >
          <header class="flex items-center justify-between border-b border-base-200 px-3 py-2.5">
            <h2 class="text-[13px] font-semibold">{stage.name}</h2>
            <span class="rounded-full bg-base-200 px-2 py-0.5 text-[11px] font-semibold tabular-nums">
              {length(Map.get(@by_stage, stage.id, []))}
            </span>
          </header>

          <div class="flex flex-col gap-2 p-2">
            <article
              :for={person <- Map.get(@by_stage, stage.id, [])}
              id={"card-#{person.profile.id}"}
              class="rounded-[7px] border border-base-200 bg-base-100 p-2.5 shadow-sm"
            >
              <div class="flex items-start justify-between gap-2">
                <div class="min-w-0">
                  <.link
                    navigate={~p"/profiles/#{person.profile.id}"}
                    class="block truncate text-[13px] font-semibold hover:text-primary"
                  >
                    {person.profile.name}
                  </.link>
                  <div class="truncate text-[11px] text-base-content/70">{person.group_name}</div>
                </div>
                <span
                  :if={person.profile.follow_up_owner}
                  title={"Responsable: #{person.profile.follow_up_owner.name}"}
                  class="flex size-6 flex-none items-center justify-center rounded-full bg-secondary/20 text-[10px] font-bold text-secondary"
                >
                  {initials(person.profile.follow_up_owner.name)}
                </span>
                <span
                  :if={!person.profile.follow_up_owner}
                  class="flex-none rounded-full bg-[#fff2ef] px-1.5 py-0.5 text-[10px] font-semibold text-[#7c1405]"
                >
                  Sin responsable
                </span>
              </div>
              <div class="mt-1.5 text-[11px] text-base-content/70">
                {last_activity_label(@last_activity[person.profile.id])}
              </div>
              <div class="mt-2 flex justify-between gap-2">
                <% prev = neighbor(@stages, stage.id, -1) %>
                <% next = neighbor(@stages, stage.id, 1) %>
                <button
                  :if={prev}
                  type="button"
                  phx-click="move"
                  phx-value-id={person.profile.id}
                  phx-value-to={prev.id}
                  title={"Regresar a «#{prev.name}»"}
                  class="btn btn-ghost btn-xs"
                >
                  <.icon name="hero-arrow-left" class="size-3.5" /> Retroceder
                </button>
                <span :if={!prev}></span>
                <button
                  :if={next}
                  type="button"
                  phx-click="move"
                  phx-value-id={person.profile.id}
                  phx-value-to={next.id}
                  title={"Avanzar a «#{next.name}»"}
                  class="btn btn-ghost btn-xs"
                >
                  Avanzar <.icon name="hero-arrow-right" class="size-3.5" />
                </button>
              </div>
            </article>
            <p
              :if={Map.get(@by_stage, stage.id, []) == []}
              class="px-1 py-4 text-center text-xs text-base-content/70"
            >
              Nadie en esta etapa.
            </p>
          </div>
        </section>
      </div>
    </Layouts.dashboard>
    """
  end
end
