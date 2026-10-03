defmodule SgAdmin.FollowUp.FollowUpSeed do
  @moduledoc """
  La ruta de seguimiento de arranque (`design_handoff_asistencia/ETAPA_10.md`
  §12): "Nuevo creyente", modelada con el reporte semanal de un departamento
  de seguimiento real — pocas etapas y el proceso en **requisitos de cierre**
  (celebración, HdC, fiesta de bienvenida, visita, lecciones del manual), con
  las fuentes de la papeleta y motivos de cierre con su `outcome`.

  Todo es datos, nada de esto es código que ramifique por nombre: una iglesia
  con otro proceso edita (o borra) lo sembrado desde `/admin/consolidacion`.
  Lo usan `OrganizationSeed` (`mix sg_admin.seed_org`) y `priv/repo/seeds.exs`.

  Los criterios de asistencia apuntan a los eventos que se pasen en
  `:celebration` y `:group_meeting`; sin ellos el de celebración se omite y el
  del grupo usa los eventos que definen presencia.
  """
  alias SgAdmin.FollowUp

  @track_name "Nuevo creyente"
  @stages ["Papeleta recibida", "En seguimiento", "En clases"]
  @sources ["Celebración", "Tarjeta de visita", "Restauración"]
  @manual_lessons 8

  @closure_reasons [
    {"Integrado a un grupo", :success},
    {"Se mudó o cambió de ciudad", :lost},
    {"Sin respuesta tras varios intentos", :lost},
    {"Declinó el seguimiento", :lost},
    {"Referido a otra iglesia", :other},
    {"Otro", :other}
  ]

  @doc """
  Crea la ruta en `org`. `opts`: `:celebration` y `:group_meeting` (eventos
  para los criterios de asistencia). Devuelve
  `%{track:, stages:, closure_reasons:, sources:, criteria:}`.
  """
  def seed_track(org, opts \\ []) do
    track =
      FollowUp.create_follow_up_track!(%{name: @track_name, organization_id: org.id},
        authorize?: false
      )

    %{
      track: track,
      stages: Enum.map(@stages, &create_stage(track, &1)),
      closure_reasons: Enum.map(@closure_reasons, &create_reason(track, &1)),
      sources: Enum.map(@sources, &create_source(track, &1)),
      criteria: Enum.map(criteria(opts), &create_criterion(track, &1))
    }
  end

  defp create_stage(track, name) do
    FollowUp.create_consolidation_stage!(%{name: name, track_id: track.id}, authorize?: false)
  end

  defp create_reason(track, {name, outcome}) do
    FollowUp.create_closure_reason!(%{name: name, outcome: outcome, track_id: track.id},
      authorize?: false
    )
  end

  defp create_source(track, name) do
    FollowUp.create_case_source!(%{name: name, track_id: track.id}, authorize?: false)
  end

  defp create_criterion(track, {kind, label, params, required?}) do
    FollowUp.create_closure_criterion!(
      %{track_id: track.id, kind: kind, label: label, params: params, required?: required?},
      authorize?: false
    )
  end

  defp criteria(opts) do
    celebration =
      case opts[:celebration] do
        nil -> []
        event -> [{:attendance, "Asistió a la celebración", attendance(event), true}]
      end

    celebration ++
      [
        {:attendance, "Asistió a su grupo", attendance(opts[:group_meeting]), true},
        {:manual_check, "Asistió a su fiesta de bienvenida", %{}, true},
        {:activity_count, "Fue visitado/a", %{"count" => 1, "kinds" => ["visit"]}, true},
        {:manual_count, "Lecciones del Manual de Fundamentos", %{"target" => @manual_lessons},
         true},
        {:manual_check, "Asistió a su primera clase", %{}, false}
      ]
  end

  # Sin evento: los que definen presencia (el criterio no nombra ninguno).
  defp attendance(nil), do: %{"count" => 1}
  defp attendance(event), do: %{"count" => 1, "event_ids" => [event.id]}
end
