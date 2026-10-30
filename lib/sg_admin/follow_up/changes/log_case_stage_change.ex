defmodule SgAdmin.FollowUp.Changes.LogCaseStageChange do
  @moduledoc """
  Backs `FollowUpCase.set_stage` — after a real change of stage, writes the
  `Activity{kind: :stage_change}` tied to the case. A no-op move logs nothing.
  """
  use Ash.Resource.Change

  alias SgAdmin.FollowUp.CaseEvents

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn changeset, case ->
      previous_id = Ash.Changeset.get_data(changeset, :stage_id)

      if previous_id != case.stage_id do
        body =
          "Consolidación: #{CaseEvents.stage_name(previous_id)} → #{CaseEvents.stage_name(case.stage_id)}"

        CaseEvents.log_stage_change(case, context.actor, body)
        SgAdmin.FollowUp.StageTasks.enter_stage(case, context.actor)
      end

      {:ok, case}
    end)
  end
end
