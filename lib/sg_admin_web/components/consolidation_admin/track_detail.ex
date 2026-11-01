defmodule SgAdminWeb.ConsolidationAdmin.TrackDetail do
  @moduledoc """
  The route detail: header and the five tabs (stages, closing criteria, closing
  reasons, sources and team), each a panel of its own.
  """
  use SgAdminWeb, :html

  import SgAdminWeb.ConsolidationAdmin.Helpers

  alias SgAdminWeb.ConsolidationAdmin.{
    CriteriaPanel,
    ReasonsPanel,
    RulesPanel,
    SourcesPanel,
    StagesPanel,
    TasksPanel,
    TeamPanel
  }

  attr :track, :map, required: true
  attr :tab, :string, required: true
  attr :flash, :map, required: true
  attr :current_profile, :map, required: true
  attr :admin_health, :map, required: true
  attr :stages, :list, required: true
  attr :show_archived?, :boolean, required: true
  attr :form_key, :integer, required: true
  attr :criteria, :list, required: true
  attr :criterion_kind, :atom, required: true
  attr :creating_criterion?, :boolean, required: true
  attr :events, :list, required: true
  attr :group_types, :list, required: true
  attr :criterion_kinds, :list, required: true
  attr :activity_kinds, :list, required: true
  attr :reasons, :list, required: true
  attr :outcomes, :list, required: true
  attr :sources, :list, required: true
  attr :task_templates, :list, required: true
  attr :team, :list, required: true
  attr :profiles, :list, required: true
  attr :groups, :list, default: []
  attr :roles, :list, required: true

  def track_detail(assigns) do
    assigns = assign(assigns, :tab_defs, tab_defs(assigns))

    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      badges={@admin_health.badges}
      active={:consolidation_stages}
      page_title="Procesos de seguimiento"
    >
      <div class="mb-1">
        <.link
          patch={~p"/admin/consolidation"}
          class="text-xs text-base-content/70 hover:text-primary"
        >
          ‹ Procesos de seguimiento
        </.link>
      </div>

      <div class="mb-3 flex flex-wrap items-center gap-3">
        <form id="rename-track" phx-change="rename_track" phx-debounce="blur" class="min-w-60 flex-1">
          <input
            type="text"
            name="name"
            value={@track.name}
            aria-label="Nombre del proceso"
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
          role="switch"
          aria-checked={to_string(@track.absence_followup?)}
          phx-click="toggle_absence_followup"
          class="flex items-center gap-2.5 whitespace-nowrap rounded-full border border-base-300 bg-base-100 py-1.5 pl-2 pr-3.5 text-[13px] font-medium"
        >
          <span class={[
            "relative inline-block h-5 w-[34px] rounded-full",
            (@track.absence_followup? && "bg-primary") || "bg-[#bab6b6]"
          ]}>
            <span class={[
              "absolute top-0.5 size-4 rounded-full bg-white",
              (@track.absence_followup? && "left-4") || "left-0.5"
            ]}></span>
          </span>
          Seguimiento de ausencias
        </button>
        <button
          type="button"
          phx-click="archive_track"
          data-confirm="¿Archivar este proceso? Sale del tablero; sus seguimientos abiertos se conservan."
          class="btn btn-ghost btn-sm whitespace-nowrap text-base-content/70 hover:text-primary"
        >
          Archivar proceso
        </button>
      </div>

      <p
        :if={@track.absence_followup?}
        class="mb-3 rounded-[7px] bg-warning px-3 py-2 text-[13px] text-warning-content"
      >
        «Abrir seguimiento» en Alertas abrirá los casos en este proceso.
      </p>

      <p
        :if={@track.public_signup_default?}
        class="mb-3 rounded-[7px] bg-warning px-3 py-2 text-[13px] text-warning-content"
      >
        Las personas que se registren en el formulario público entrarán a este proceso.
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
          {label}
          <span :if={count} class="ml-0.5 text-xs font-medium text-base-content/70">{count}</span>
        </.link>
      </nav>

      <RulesPanel.panel
        :if={@tab == "rules"}
        track={@track}
        stages={Enum.reject(@stages, & &1.archived_at)}
      />
      <StagesPanel.panel
        :if={@tab == "stages"}
        stages={@stages}
        show_archived?={@show_archived?}
        form_key={@form_key}
      />
      <CriteriaPanel.panel
        :if={@tab == "criteria"}
        criteria={@criteria}
        criterion_kind={@criterion_kind}
        creating_criterion?={@creating_criterion?}
        form_key={@form_key}
        events={@events}
        group_types={@group_types}
        criterion_kinds={@criterion_kinds}
        activity_kinds={@activity_kinds}
      />
      <ReasonsPanel.panel
        :if={@tab == "reasons"}
        reasons={@reasons}
        outcomes={@outcomes}
        form_key={@form_key}
      />
      <SourcesPanel.panel :if={@tab == "sources"} sources={@sources} form_key={@form_key} />
      <TasksPanel.panel
        :if={@tab == "tasks"}
        stages={Enum.reject(@stages, & &1.archived_at)}
        templates={@task_templates}
        form_key={@form_key}
      />
      <TeamPanel.panel
        :if={@tab == "team"}
        team={@team}
        profiles={@profiles}
        groups={@groups}
        roles={@roles}
        form_key={@form_key}
      />
    </Layouts.admin>
    """
  end

  # ── Etapas ──

  defp tab_defs(assigns) do
    [
      {"stages", "Pasos", length(Enum.reject(assigns.stages, & &1.archived_at))},
      {"criteria", "Qué falta para cerrar", length(assigns.criteria)},
      {"reasons", "Motivos de cierre", length(assigns.reasons)},
      {"sources", "Fuentes", length(assigns.sources)},
      {"tasks", "Tareas por paso", length(assigns.task_templates)},
      {"rules", "Plazos y reportes", nil},
      {"team", "Equipo", length(assigns.team)}
    ]
  end
end
