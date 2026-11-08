defmodule SgAdminWeb.TeamComponents do
  @moduledoc """
  A supervisor's view of their leaders (`SgAdmin.FollowUp.LeaderHealth`): a
  state chip with icon and word (never colour alone) and the «Tu equipo» card
  on Hoy, which lists only the leaders that need a look.
  """
  use Phoenix.Component

  use Phoenix.VerifiedRoutes,
    endpoint: SgAdminWeb.Endpoint,
    router: SgAdminWeb.Router,
    statics: SgAdminWeb.static_paths()

  alias SgAdminWeb.Helpers.EsDate

  @doc "Leaders worth a look on Hoy, at most `limit`."
  def attention(team, limit \\ 3),
    do: team |> Enum.filter(&(&1.state in [:stalled, :busy])) |> Enum.take(limit)

  def state_label(:stalled), do: "Sin movimiento"
  def state_label(:busy), do: "Con pendientes"
  def state_label(:on_track), do: "Al día"
  def state_label(:no_load), do: "Sin pendientes"

  defp state_icon(:stalled), do: "▲"
  defp state_icon(:busy), do: "●"
  defp state_icon(:on_track), do: "✓"
  defp state_icon(:no_load), do: "–"

  defp state_class(:stalled), do: "bg-[#fff2ef] text-[#7c1405]"
  defp state_class(:busy), do: "bg-base-300 text-base-content"
  defp state_class(_), do: "bg-base-200 text-base-content/70"

  @doc "«3 por contactar · 1 tarea vencida», or nil when nothing waits."
  def load_line(%{load: 0}), do: nil

  def load_line(h) do
    [
      plural(h.alerts, "por contactar", "por contactar"),
      plural(h.overdue_tasks, "tarea vencida", "tareas vencidas"),
      plural(h.aged_cases, "seguimiento sin atender", "seguimientos sin atender"),
      plural(h.silent_groups, "grupo sin registrar", "grupos sin registrar")
    ]
    |> Enum.reject(&is_nil/1)
    |> Enum.join(" · ")
  end

  defp plural(0, _one, _many), do: nil
  defp plural(1, one, _many), do: "1 #{one}"
  defp plural(n, _one, many), do: "#{n} #{many}"

  @doc "«7 acciones en 14 días (antes 4)» or «sin acciones en 14 días»."
  def activity_line(%{actions_14d: 0, last_action_on: nil}), do: "sin acciones en 14 días"

  def activity_line(%{actions_14d: 0, last_action_on: on}),
    do: "sin acciones en 14 días · última #{EsDate.short(on)}"

  def activity_line(h) do
    n = if h.actions_14d == 1, do: "1 acción", else: "#{h.actions_14d} acciones"
    "#{n} en 14 días (antes #{h.actions_prev_14d})"
  end

  attr :state, :atom, required: true

  def state_chip(assigns) do
    ~H"""
    <span class={["rounded-full px-2 py-0.5 text-[11px] font-semibold", state_class(@state)]}>
      <span aria-hidden="true">{state_icon(@state)}</span> {state_label(@state)}
    </span>
    """
  end

  attr :team, :list, required: true

  def team_card(assigns) do
    assigns = assign(assigns, :shown, attention(assigns.team))

    ~H"""
    <div :if={@team != []} id="team-card" class="rounded-lg border border-base-300 bg-base-100">
      <div class="border-b border-base-200 px-4 py-3">
        <div class="text-sm font-semibold">Tu equipo</div>
        <div class="text-xs text-base-content/70">
          {summary(@team)}
        </div>
      </div>
      <.link
        :for={h <- @shown}
        navigate={~p"/profiles/#{h.profile.id}"}
        class="block border-b border-base-200 px-4 py-3 last:border-b-0"
      >
        <div class="flex flex-wrap items-center gap-2">
          <span class="text-[13px] font-semibold">{h.profile.name}</span>
          <.state_chip state={h.state} />
        </div>
        <div class="mt-0.5 text-xs">{load_line(h)}</div>
        <div class="text-xs text-base-content/70">{activity_line(h)}</div>
      </.link>
      <.link
        navigate={~p"/people?filter=leaders"}
        class="block px-4 py-2.5 text-xs font-semibold text-primary"
      >
        Ver todo el equipo ({length(@team)}) ›
      </.link>
    </div>
    """
  end

  @doc "Skeleton while the leader states load."
  def team_loading(assigns) do
    ~H"""
    <div
      id="team-loading"
      aria-busy="true"
      class="rounded-lg border border-base-300 bg-base-100 px-4 py-3"
    >
      <div class="text-sm font-semibold">Tu equipo</div>
      <div class="mt-2 h-3 w-2/3 animate-pulse rounded bg-base-300"></div>
      <div class="mt-2 h-3 w-1/2 animate-pulse rounded bg-base-300"></div>
    </div>
    """
  end

  @doc "Shown if the calculation crashes; Hoy stays usable."
  def team_failed(assigns) do
    ~H"""
    <div id="team-failed" class="rounded-lg border border-base-300 bg-base-100 px-4 py-3 text-xs">
      No pudimos calcular el estado del equipo. Recarga la página para reintentar.
    </div>
    """
  end

  defp summary(team) do
    case length(attention(team, length(team))) do
      0 -> "Todo tu equipo está al día."
      1 -> "1 de #{length(team)} líderes necesita algo"
      n -> "#{n} de #{length(team)} líderes necesitan algo"
    end
  end
end
