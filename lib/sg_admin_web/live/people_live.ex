defmodule SgAdminWeb.PeopleLive do
  @moduledoc """
  The Personas directory (`/people`) — `design_handoff_asistencia` §6,
  PLAN.md Etapa 7. Every person in the leader's managed subtree with a
  six-week attendance pulse; the entry point to a profile, so the profile
  is never reached without a listing.

  Search by name + a `Todas / En riesgo / Líderes / Sin responsable / En
  consolidación` segment, both as query params. "En riesgo" is the
  `AttendanceAlerts` streak set, not `< 65%`. The last two (ETAPA_9.md §5b)
  read `follow_up_owner_id` / el caso de seguimiento abierto (`FollowUpCase`).
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.FollowUp.NetworkActivity
  alias SgAdmin.Groups
  alias SgAdmin.Groups.NetworkPeople
  alias SgAdminWeb.Helpers.EsDate
  alias SgAdminWeb.TeamComponents

  # Three tabs are enough for the everyday question ("who needs me?"); the
  # follow-up filters stay one tap away under "Más" so no URL or query is lost.
  @segments [
    {"all", "Todas"},
    {"at_risk", "Necesitan atención"},
    {"leaders", "Líderes"}
  ]
  @more_segments [
    {"unassigned", "Sin responsable"},
    {"consolidation", "Con caso abierto"}
  ]
  @segment_keys Enum.map(@segments ++ @more_segments, &elem(&1, 0))

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user
    profile = socket.assigns.current_profile

    scope_groups =
      Groups.list_groups_led_by!(actor: actor, query: [filter: [leaders: [id: profile.id]]])

    {:ok, assign(socket, scope_groups: scope_groups, page_title: "Personas")}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    query = params["q"] || ""
    filter = if params["filter"] in @segment_keys, do: params["filter"], else: "all"

    people =
      NetworkPeople.list(socket.assigns.scope_groups, socket.assigns.current_user,
        query: query,
        filter: filter
      )

    # Solo en «Líderes»: cuándo registró cada uno su última actividad.
    last_activity =
      if filter == "leaders",
        do:
          NetworkActivity.last_activity(
            socket.assigns.current_user,
            Enum.map(people, & &1.profile.id),
            SgAdmin.LocalDate.today()
          ),
        else: %{}

    {:noreply,
     socket
     |> assign(people: people, query: query, filter: filter, last_activity: last_activity)
     |> assign_health(filter)}
  end

  # The leader states run the alert engine, so they load after the list is
  # already on screen (the date-only label stands in until they arrive).
  defp assign_health(socket, "leaders") do
    scope = socket.assigns.scope_groups
    actor = socket.assigns.current_user

    assign_async(socket, :health, fn ->
      health =
        scope
        |> SgAdmin.FollowUp.LeaderHealth.for_scope(actor, SgAdmin.LocalDate.today())
        |> Map.new(&{&1.profile.id, &1})

      {:ok, %{health: health}}
    end)
  end

  defp assign_health(socket, _filter),
    do: assign(socket, :health, Phoenix.LiveView.AsyncResult.ok(%{}))

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, push_patch(socket, to: people_path(q, socket.assigns.filter))}
  end

  def handle_event("filter", %{"filter" => filter}, socket) do
    {:noreply, push_patch(socket, to: people_path(socket.assigns.query, filter))}
  end

  defp people_path(query, filter) do
    params = Enum.reject([q: query, filter: filter], fn {_, v} -> v in [nil, "", "all"] end)
    if params == [], do: ~p"/people", else: ~p"/people?#{params}"
  end

  # --- rendering helpers ---------------------------------------------

  defp segments, do: @segments
  defp more_segments, do: @more_segments

  defp more_active?(filter), do: List.keymember?(@more_segments, filter, 0)

  defp more_label(filter) do
    case List.keyfind(@more_segments, filter, 0) do
      {_, label} -> label
      nil -> "Más"
    end
  end

  # Border style/width carries the status too, not just background color
  # (handoff_ux_sugerencias.md #7) — same treatment as attendance_live.ex's
  # history_dot_class/1 and profile_live.ex's cell_class/1.
  defp cell_class(:present), do: "bg-success"
  defp cell_class(:justified), do: "bg-warning border border-dashed border-base-content/40"
  defp cell_class(:absent), do: "bg-error border-2 border-base-content/60"
  defp cell_class(_), do: "bg-[#eae7e7] border border-dotted border-base-content/30"

  defp format_percent(nil), do: "—"
  defp format_percent(p), do: "#{p}%"

  defp last_seen_label(nil), do: {"—", "bg-base-300 text-base-content/70"}

  defp last_seen_label(date) do
    if Date.compare(
         Date.beginning_of_week(date),
         Date.beginning_of_week(SgAdmin.LocalDate.today())
       ) == :eq do
      {EsDate.short(date), "bg-base-300 text-base-content/70"}
    else
      {EsDate.short(date), "bg-[#fff2ef] text-[#7c1405]"}
    end
  end

  defp activity_label(last_activity, %{ok?: true, result: health}, person) do
    case health[person.profile.id] do
      nil -> activity_label(last_activity, person)
      h -> health_label(h)
    end
  end

  defp activity_label(last_activity, _loading_or_failed, person),
    do: activity_label(last_activity, person)

  defp health_label(h) do
    [
      TeamComponents.state_label(h.state),
      TeamComponents.load_line(h),
      TeamComponents.activity_line(h)
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end

  defp activity_label(last_activity, person) do
    case last_activity[person.profile.id] do
      nil -> "sin actividad en 60 días"
      on -> "última actividad #{EsDate.short(on)}"
    end
  end

  defp role_label(%{guest?: true}), do: "Invitado"
  defp role_label(%{leader?: true}), do: "Líder"
  defp role_label(_person), do: "Miembro"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title="Gente"
      crumb={"#{length(@people)} #{(length(@people) == 1 && "persona") || "personas"}"}
      active={:people}
    >
      <Layouts.people_cases_segment active={:people} />
      <div class="rounded-lg border border-base-300 bg-base-100">
        <div class="flex flex-col gap-3 border-b border-base-200 px-4 py-3 lg:flex-row lg:flex-wrap lg:items-center lg:justify-between">
          <div class="flex items-center gap-3 text-sm font-semibold">
            {length(@people)} {(length(@people) == 1 && "persona") || "personas"} a tu cargo
          </div>
          <div class="flex flex-col gap-2 lg:flex-row lg:flex-wrap lg:items-center">
            <form id="people-search" phx-change="search" phx-submit="search">
              <input
                type="text"
                name="q"
                value={@query}
                placeholder="Buscar por nombre"
                autocomplete="off"
                phx-debounce="200"
                class="h-11 w-full rounded-[7px] border border-[#bab6b6] bg-base-100 px-2.5 text-[13px] lg:h-8 lg:w-52"
              />
            </form>
            <%!-- The scroller holds only the segments: an overflow container clips
                 the "Más" dropdown, so that lives next to it, not inside. --%>
            <div class="-mx-1 flex gap-0.5 rounded-[7px] border border-base-300 bg-base-200 p-0.5 lg:mx-0">
              <div class="flex min-w-0 gap-0.5 overflow-x-auto">
                <button
                  :for={{key, label} <- segments()}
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
              <details id="people-more-filters" class="dropdown dropdown-end">
                <summary class={[
                  "flex cursor-pointer list-none items-center gap-1 whitespace-nowrap rounded-[5px] px-3 py-1.5 text-xs transition-colors lg:px-2.5 lg:py-1 [&::-webkit-details-marker]:hidden",
                  (more_active?(@filter) && "bg-base-100 font-semibold shadow-sm") ||
                    "font-medium text-base-content/70"
                ]}>
                  {more_label(@filter)} <span class="text-[10px]">▾</span>
                </summary>
                <ul class="menu dropdown-content z-30 mt-1 w-56 rounded-box border border-base-300 bg-base-100 p-1 shadow-lg">
                  <li :for={{key, label} <- more_segments()}>
                    <button
                      type="button"
                      phx-click="filter"
                      phx-value-filter={key}
                      class={@filter == key && "font-semibold"}
                    >
                      {label}
                    </button>
                  </li>
                </ul>
              </details>
            </div>
          </div>
        </div>

        <%!-- Mobile: tappable person rows (design_handoff Fase 1 "Gente"). --%>
        <div class="flex flex-col lg:hidden">
          <.link
            :for={person <- @people}
            navigate={~p"/profiles/#{person.profile.id}"}
            class="flex items-center gap-3 border-b border-base-200 px-4 py-3 last:border-0"
          >
            <div class="min-w-0 flex-1">
              <div class="truncate text-[15px] font-semibold">{person.profile.name}</div>
              <%!-- The group name only says something when the leader has several. --%>
              <div class="truncate text-xs text-base-content/70 [&>span+span]:before:content-['·_']">
                <span :if={length(@scope_groups) > 1}>{person.group_name}</span>
                <span :if={@filter == "leaders"}>{activity_label(@last_activity, @health, person)}</span>
                <span :if={person.guest?}>invitado</span>
                <span :if={person.at_risk?} class="text-error">en riesgo</span>
                <span :if={person.profile.open_follow_up_case}>
                  {person.profile.open_follow_up_case.stage.name}
                </span>
              </div>
            </div>
            <% {label, chip} = last_seen_label(person.last_seen) %>
            <span class={["flex-none rounded-full px-2 py-0.5 text-xs font-semibold", chip]}>
              {(person.last_seen && "Vino #{label}") || "Sin datos"}
            </span>
          </.link>
          <p :if={@people == []} class="px-4 py-8 text-center text-sm text-base-content/70">
            {(@scope_groups == [] && "No lideras ningún grupo todavía.") ||
              "Nadie coincide con esta búsqueda."}
          </p>
        </div>

        <div class="hidden overflow-x-auto lg:block">
          <table class="w-full min-w-[820px] text-[13px]">
            <thead>
              <tr class="text-[11px] font-semibold text-base-content/70 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-2.5 [&>th]:py-2.5 [&>th:first-child]:pl-4">
                <th class="text-left">Persona</th>
                <th class="text-left">Grupo</th>
                <th class="text-left">Mentor</th>
                <th class="text-left">Seguimiento</th>
                <th class="text-left">Últimas 6</th>
                <th class="text-right">%</th>
                <th class="text-left">Última vez</th>
                <th></th>
              </tr>
            </thead>
            <tbody>
              <tr
                :for={person <- @people}
                class="[&>td]:border-b [&>td]:border-base-200 [&>td]:px-2.5 [&>td]:py-2.5 [&>td:first-child]:pl-4"
              >
                <td>
                  <.link
                    navigate={~p"/profiles/#{person.profile.id}"}
                    class="font-semibold hover:text-primary"
                  >
                    {person.profile.name}
                  </.link>
                  <div class="text-xs text-base-content/70">
                    {role_label(person)}
                    <span :if={person.at_risk?} class="ml-1 text-error">· en riesgo</span>
                    <span :if={@filter == "leaders"} class="ml-1">
                      · {activity_label(@last_activity, @health, person)}
                    </span>
                  </div>
                </td>
                <td class="text-base-content/70">{person.group_name}</td>
                <td class="text-base-content/70">{person.mentor_name || "—"}</td>
                <td class="text-base-content/70">
                  {(person.profile.open_follow_up_case &&
                      person.profile.open_follow_up_case.stage.name) ||
                    "—"}
                </td>
                <td>
                  <div class="flex gap-[3px]">
                    <span
                      :for={status <- person.strip}
                      class={["h-4 w-[9px] rounded-[2px]", cell_class(status)]}
                    />
                  </div>
                </td>
                <td class="text-right font-semibold tabular-nums">
                  {format_percent(person.percent)}
                </td>
                <td>
                  <% {label, chip} = last_seen_label(person.last_seen) %>
                  <span class={["rounded-full px-2 py-0.5 text-xs font-semibold", chip]}>{label}</span>
                </td>
                <td class="whitespace-nowrap py-2 pr-3 text-right">
                  <.link
                    navigate={~p"/profiles/#{person.profile.id}"}
                    class="rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-1 text-xs font-semibold text-base-content/70 hover:bg-base-200"
                  >
                    Ver perfil
                  </.link>
                </td>
              </tr>
              <tr :if={@people == []}>
                <td colspan="8" class="px-4 py-8 text-center text-sm text-base-content/70">
                  {(@scope_groups == [] && "No lideras ningún grupo todavía.") ||
                    "Nadie coincide con esta búsqueda."}
                </td>
              </tr>
            </tbody>
          </table>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end
end
