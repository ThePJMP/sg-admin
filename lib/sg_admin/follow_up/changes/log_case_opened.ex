defmodule SgAdmin.FollowUp.Changes.LogCaseOpened do
  @moduledoc """
  Backs `FollowUpCase.open_case` — after creating the case, writes the
  `Activity{kind: :case_opened}` on the person's timeline and mirrors the
  owner (if any) onto `Profile.follow_up_owner_id`.
  """
  use Ash.Resource.Change

  alias SgAdmin.FollowUp.CaseEvents

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn _changeset, case ->
      owner =
        if case.owner_id, do: " · responsable: #{CaseEvents.owner_name(case.owner_id)}", else: ""

      CaseEvents.log_opened(
        case,
        context.actor,
        "Caso abierto en #{CaseEvents.track_name(case.track_id)}#{owner}"
      )

      if case.owner_id, do: CaseEvents.sync_profile_owner(case)
      SgAdmin.FollowUp.StageTasks.enter_stage(case, context.actor)
      {:ok, case}
    end)
  end
end
