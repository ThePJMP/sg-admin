defmodule SgAdmin.Accounts.Changes.LogConsolidationStageChange do
  @moduledoc """
  Backs `Profile.set_consolidation_stage` — after a real change to
  `consolidation_stage_id`, autogenerates an `Activity{kind: :stage_change}`
  on this profile (`design_handoff_asistencia` ETAPA_9.md §3: "avanzó/
  retrocedió en el embudo"). Same shape as `LogFollowUpOwnerChange`; a
  no-op move logs nothing.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn changeset, profile ->
      previous_id = Ash.Changeset.get_data(changeset, :consolidation_stage_id)
      new_id = profile.consolidation_stage_id

      if previous_id != new_id do
        body = "Consolidación: #{stage_name(previous_id)} → #{stage_name(new_id)}"

        SgAdmin.Groups.log_stage_change!(%{body: body, profile_id: profile.id},
          actor: context.actor,
          authorize?: false
        )
      end

      {:ok, profile}
    end)
  end

  defp stage_name(nil), do: "fuera del embudo"

  defp stage_name(stage_id) do
    case Ash.get(SgAdmin.Groups.ConsolidationStage, stage_id,
           action: :all_including_archived,
           authorize?: false
         ) do
      {:ok, stage} -> stage.name
      {:error, _} -> "fuera del embudo"
    end
  end
end
