defmodule SgAdminWeb.ConsolidationMetricsLive do
  @moduledoc """
  Métricas de una ruta de seguimiento (`/consolidation/metrics`) —
  `ETAPA_10.md` §8, 10d. Las calcula `SgAdmin.FollowUp.TrackMetrics`; aquí
  solo se elige ruta, periodo y cómo agrupar el origen, y se pintan las
  secciones (`SgAdminWeb.MetricsComponents`).

  Cada quien ve las métricas **de los seguimientos que ve en el tablero**
  (`TrackMetrics` lee con el actor, así que aplica la política del caso): la
  coordinación de la ruta y admin, la ruta completa; un líder o coordinador de
  red, los de su red y los que lleva. Cuando el alcance es parcial la pantalla
  lo dice. Sin ninguna ruta creada, vuelve al tablero.

  Estado en la URL (`?track=&periodo=&por=`), como el tablero.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.TrackMetrics
  alias SgAdminWeb.MetricsComponents

  @periods [
    {"90", 90, "los últimos 90 días"},
    {"180", 180, "los últimos 6 meses"},
    {"365", 365, "el último año"},
    {"todo", :all, "todo el tiempo"}
  ]
  @default_period "90"

  @impl true
  def mount(_params, _session, socket) do
    case FollowUp.list_follow_up_tracks!(actor: socket.assigns.current_user) do
      [] ->
        {:ok,
         socket
         |> put_flash(:error, "Todavía no hay procesos de seguimiento.")
         |> push_navigate(to: ~p"/consolidation")}

      tracks ->
        {:ok,
         assign(socket, page_title: "Métricas de la ruta", tracks: tracks, periods: @periods)}
    end
  end

  @impl true
  def handle_params(params, _uri, socket) do
    track =
      Enum.find(socket.assigns.tracks, &(&1.id == params["track"])) ||
        default_track(socket.assigns.tracks, socket.assigns.current_user)

    period_key =
      if params["periodo"] in Enum.map(@periods, &elem(&1, 0)),
        do: params["periodo"],
        else: @default_period

    by = if params["por"] == "fuente", do: :source, else: :event

    {_key, period, _label} = List.keyfind(@periods, period_key, 0)

    {:noreply,
     assign(socket,
       track: track,
       period_key: period_key,
       by: by,
       full_scope?:
         full_scope?(socket.assigns.current_user, socket.assigns.current_profile, track),
       metrics:
         TrackMetrics.build(track, actor: socket.assigns.current_user, period: period, by: by)
     )}
  end

  @impl true
  def handle_event("select_track", %{"track" => track_id}, socket) do
    {:noreply,
     push_patch(socket, to: metrics_path(track_id, socket.assigns.period_key, socket.assigns.by))}
  end

  def handle_event("select_period", %{"periodo" => period_key}, socket) do
    {:noreply,
     push_patch(socket, to: metrics_path(socket.assigns.track.id, period_key, socket.assigns.by))}
  end

  def handle_event("set_by", %{"by" => by}, socket) do
    by = if by == "source", do: :source, else: :event

    {:noreply,
     push_patch(socket, to: metrics_path(socket.assigns.track.id, socket.assigns.period_key, by))}
  end

  defp metrics_path(track_id, period_key, by),
    do: ~p"/consolidation/metrics?#{[track: track_id, periodo: period_key, por: by_param(by)]}"

  defp by_param(:source), do: "fuente"
  defp by_param(:event), do: "evento"

  # Without `?track=`, the first route where the actor sees any case (an
  # empty one has nothing to show); else the first.
  defp default_track(tracks, actor) do
    with_cases =
      [actor: actor, query: [select: [:track_id]]]
      |> FollowUp.list_follow_up_cases!()
      |> MapSet.new(& &1.track_id)

    Enum.find(tracks, &MapSet.member?(with_cases, &1.id)) || hd(tracks)
  end

  # Admins and the route's coordination for the whole route see every case of
  # it; anyone else (including a coordinator of just some networks) sees the
  # part the case policy lets through.
  defp full_scope?(%{admin: true}, _profile, _track), do: true

  defp full_scope?(_actor, profile, track),
    do: SgAdmin.FollowUp.TeamScope.coverage(profile.id, [:coordinator])[track.id] == :all

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title="Métricas de la ruta"
      crumb={@track.name}
      active={:consolidation}
      back={~p"/consolidation"}
    >
      <:controls>
        <form :if={length(@tracks) > 1} phx-change="select_track" id="track-form">
          <select aria-label="Ruta" name="track" class="select select-sm rounded-[7px]">
            <option :for={t <- @tracks} value={t.id} selected={t.id == @track.id}>{t.name}</option>
          </select>
        </form>
        <form phx-change="select_period" id="period-form">
          <label class="flex items-center gap-1.5 text-xs text-base-content/70">
            Abiertos en
            <select aria-label="Periodo" name="periodo" class="select select-sm rounded-[7px]">
              <option :for={{key, _days, label} <- @periods} value={key} selected={key == @period_key}>
                {label}
              </option>
            </select>
          </label>
        </form>
      </:controls>

      <div class="flex flex-col gap-5">
        <div>
          <.link
            navigate={~p"/consolidation?track=#{@track.id}"}
            class="text-xs font-semibold text-base-content/70 hover:text-primary"
          >
            ← Casos
          </.link>
          <p class="mt-1.5 text-[13px] text-base-content/70">
            Cómo avanzan los seguimientos abiertos en el periodo, de dónde llegan y cómo terminan.
          </p>
        </div>

        <p
          :if={!@full_scope?}
          id="metrics-partial-scope"
          class="rounded-[7px] bg-base-200 px-3 py-2 text-[13px] text-base-content/70"
        >
          Ves las métricas de los seguimientos de tu red y de los que llevas. La coordinación de la ruta ve todos.
        </p>

        <MetricsComponents.kpi_tiles kpis={@metrics.kpis} />
        <MetricsComponents.origin_table rows={@metrics.origin} by={@metrics.by} />

        <div class="flex flex-wrap items-stretch gap-4">
          <MetricsComponents.stage_bars stages={@metrics.stages} />
          <MetricsComponents.outcome_breakdown outcomes={@metrics.outcomes} />
        </div>

        <MetricsComponents.aged_list
          aged={@metrics.aged}
          aged_count={@metrics.aged_count}
          board_path={~p"/consolidation?track=#{@track.id}&filter=aging"}
        />
      </div>
    </Layouts.dashboard>
    """
  end
end
