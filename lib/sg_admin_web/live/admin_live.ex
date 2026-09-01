defmodule SgAdminWeb.AdminLive do
  @moduledoc """
  Portada del panel de administración (`/admin`) — `design_handoff_admin`
  §2, PLAN.md Etapa 3. No es un dashboard de métricas: es la lista de lo que
  está roto. Cuatro conteos base y "Cosas que arreglar", ordenado por lo que
  invalida una medición, no por antigüedad. Todo sale de
  `SgAdmin.Groups.SystemHealth` (vía `AdminBadgesHook`, `@admin_health`).
  """
  use SgAdminWeb, :live_view

  @impl true
  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user

    org_name =
      case SgAdmin.Groups.list_organizations!(actor: actor) do
        [%{name: name} | _] -> name
        _ -> nil
      end

    {:ok, assign(socket, page_title: "Salud del sistema", org_name: org_name)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      org_name={@org_name}
      active={:health}
      badges={@admin_health.badges}
      page_title="Salud del sistema"
      subtitle="Lo que impide que los números del Panel de red signifiquen algo. Ordenado por lo que rompe una medición, no por antigüedad."
    >
      <div class="grid grid-cols-2 gap-4 lg:grid-cols-4">
        <div
          :for={stat <- @admin_health.stats}
          class="card border border-base-300 bg-base-100 p-4 shadow-sm"
        >
          <p class="text-xs uppercase tracking-wide text-base-content/60">{stat.label}</p>
          <p class={[
            "mt-1 text-2xl font-bold tabular-nums",
            Map.get(stat, :emphasis) && "text-primary"
          ]}>
            {stat.value}
          </p>
          <p class="mt-0.5 text-xs text-base-content/50">{stat.note}</p>
        </div>
      </div>

      <h2 class="mb-2 mt-8 text-xs font-semibold uppercase tracking-wide text-base-content/50">
        Cosas que arreglar
      </h2>

      <div
        :if={@admin_health.issues == []}
        class="card border border-base-300 bg-base-100 p-6 text-sm text-base-content/60 shadow-sm"
      >
        Nada roto ahora mismo. Cada grupo tiene líder, cada tipo reporta un evento y no hay fichas
        sueltas ni duplicadas.
      </div>

      <ul
        :if={@admin_health.issues != []}
        class="overflow-hidden rounded-lg border border-base-300 bg-base-100 shadow-sm"
      >
        <li
          :for={issue <- @admin_health.issues}
          class="flex flex-col gap-3 border-b border-base-200 p-4 last:border-0 sm:flex-row sm:items-center sm:gap-5"
        >
          <span class={[
            "mt-1 size-2 flex-none rounded-sm sm:mt-0",
            (issue.severity == :critical && "bg-primary") || "bg-base-300"
          ]} />
          <div class="min-w-0 flex-1">
            <p class="text-sm font-semibold">{issue.title}</p>
            <p class="mt-0.5 text-[13px] text-base-content/60">{issue.detail}</p>
          </div>
          <.link
            navigate={issue.to}
            class="btn btn-outline btn-sm flex-none self-start sm:self-center"
          >
            {issue.action}
          </.link>
        </li>
      </ul>
    </Layouts.admin>
    """
  end
end
