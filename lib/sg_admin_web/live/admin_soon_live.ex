defmodule SgAdminWeb.AdminSoonLive do
  @moduledoc """
  Marcador de posición para las secciones de administración cuyo diseño ya
  está aprobado (`design_handoff_admin/PLAN.md`) pero cuya etapa aún no se ha
  implementado. Cada una entra por su `live_action` y se reemplaza por su
  LiveView real en la etapa correspondiente.
  """
  use SgAdminWeb, :live_view

  @sections %{
    people:
      {:people, "Personas", "Etapa 6",
       "Altas, cambios de grupo, columna de acceso y entrada a la fusión de duplicados."},
    alerts_config:
      {:alerts_config, "Configuración de alertas", "Etapa 7",
       "Umbral de ausencias seguidas y conmutadores de la regla base de la iglesia."},
    absence_reasons:
      {:absence_reasons, "Motivos de ausencia", "Etapa 8",
       "Catálogo de motivos con su efecto sobre la racha y usos del mes."},
    audit:
      {:audit, "Registro de auditoría", "Etapa 9",
       "Lectura del paper trail de Ash: quién cambió qué y qué valor tenía antes."}
  }

  @impl true
  def mount(_params, _session, socket) do
    {active, title, etapa, blurb} = Map.fetch!(@sections, socket.assigns.live_action)

    {:ok, assign(socket, active: active, page_title: title, etapa: etapa, blurb: blurb)}
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      active={@active}
      badges={@admin_health.badges}
      page_title={@page_title}
    >
      <div class="card border border-base-300 bg-base-100 p-6 shadow-sm">
        <p class="text-xs font-semibold uppercase tracking-wide text-primary">
          Pendiente · {@etapa}
        </p>
        <p class="mt-2 max-w-[60ch] text-sm text-base-content/70">{@blurb}</p>
      </div>
    </Layouts.admin>
    """
  end
end
