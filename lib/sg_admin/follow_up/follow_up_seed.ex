defmodule SgAdmin.FollowUp.FollowUpSeed do
  @moduledoc """
  La ruta de seguimiento de arranque (`design_handoff_asistencia/ETAPA_10.md`
  §12): "Nuevo creyente", modelada con el reporte semanal de un departamento
  de seguimiento real — pocas etapas y el proceso en **requisitos de cierre**
  (celebración, HdC, fiesta de bienvenida, visita, lecciones del manual), con
  las fuentes de la papeleta y motivos de cierre con su `outcome`.

  Todo es datos, nada de esto es código que ramifique por nombre: una iglesia
  con otro proceso edita (o borra) lo sembrado desde `/admin/consolidation`.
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

  # El reporte se entrega los jueves (4); sin contacto en dos semanas, el
  # seguimiento se marca envejecido; la papeleta debe atenderse en 3 días.
  @report_weekday 4
  @aging_days 14
  @stage_deadlines %{"Papeleta recibida" => 3}

  # `{paso, texto, días, a quién}`. Sin responsable, o si va a la coordinación,
  # la tarea se crea para cada coordinador de la ruta.
  @stage_tasks [
    {"Papeleta recibida", "Llamar para darle la bienvenida", 1, :owner},
    {"En seguimiento", "Hacer la primera visita", 7, :owner},
    {"En seguimiento", "Revisar cómo va el seguimiento", 14, :coordinator},
    {"En clases", "Confirmar que sigue asistiendo a las clases", 7, :owner}
  ]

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
  `%{track:, stages:, closure_reasons:, sources:, criteria:, task_templates:}`.
  """
  def seed_track(org, opts \\ []) do
    track =
      %{name: @track_name, organization_id: org.id}
      |> FollowUp.create_follow_up_track!(authorize?: false)
      |> FollowUp.update_follow_up_track!(
        %{report_weekday: @report_weekday, aging_days: @aging_days},
        authorize?: false
      )

    stages = Enum.map(@stages, &create_stage(track, &1))

    %{
      track: track,
      stages: stages,
      closure_reasons: Enum.map(@closure_reasons, &create_reason(track, &1)),
      sources: Enum.map(@sources, &create_source(track, &1)),
      criteria: Enum.map(criteria(opts), &create_criterion(track, &1)),
      task_templates: Enum.map(@stage_tasks, &create_task_template(stages, &1))
    }
  end

  defp create_stage(track, name) do
    stage =
      FollowUp.create_consolidation_stage!(%{name: name, track_id: track.id}, authorize?: false)

    case Map.fetch(@stage_deadlines, name) do
      {:ok, days} ->
        FollowUp.update_consolidation_stage!(stage, %{sla_days: days}, authorize?: false)

      :error ->
        stage
    end
  end

  defp create_task_template(stages, {stage_name, body, days, assignee}) do
    stage = Enum.find(stages, &(&1.name == stage_name))

    FollowUp.create_stage_task_template!(
      %{stage_id: stage.id, body: body, days: days, assignee: assignee},
      authorize?: false
    )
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
