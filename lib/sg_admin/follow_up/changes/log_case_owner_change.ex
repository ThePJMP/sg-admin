defmodule SgAdmin.FollowUp.Changes.LogCaseOwnerChange do
  @moduledoc """
  Backs `FollowUpCase.assign_owner` — after a real change of owner, writes
  the `Activity{kind: :handoff}` (tied to the case) and mirrors the new
  owner onto `Profile.follow_up_owner_id`. A no-op reassignment logs nothing.
  """
  use Ash.Resource.Change

  alias SgAdmin.FollowUp.CaseEvents

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn changeset, case ->
      previous_id = Ash.Changeset.get_data(changeset, :owner_id)

      if previous_id != case.owner_id do
        body =
          "Responsable de seguimiento: #{CaseEvents.owner_name(previous_id)} → #{CaseEvents.owner_name(case.owner_id)}"

        CaseEvents.log_handoff(case, context.actor, body)
        CaseEvents.sync_profile_owner(case)
        SgAdmin.FollowUp.StageTasks.rebuild_owner_tasks(case, context.actor)
      end

      {:ok, case}
    end)
  end
end
