defmodule SgAdmin.FollowUp.Changes.ReturnToWorkingStage do
  @moduledoc """
  For `FollowUpCase.reopen`: a case closed from an exit stage (`:done` /
  `:lost`) would reopen still parked there, where `CaseAging` and `CaseInbox`
  ignore it. Put it back in the route's initial stage instead.
  """
  use Ash.Resource.Change

  alias SgAdmin.FollowUp.{CaseExit, ConsolidationStage}

  @impl true
  def change(changeset, _opts, _context) do
    stage_id = Ash.Changeset.get_data(changeset, :stage_id)
    track_id = Ash.Changeset.get_data(changeset, :track_id)
    stages = SgAdmin.FollowUp.list_track_stages!(track_id, authorize?: false)

    parked? = Enum.any?(stages, &(&1.id == stage_id and CaseExit.exit_kind?(&1.kind)))

    if parked? and stages != [] do
      Ash.Changeset.force_change_attribute(
        changeset,
        :stage_id,
        ConsolidationStage.initial(stages).id
      )
    else
      changeset
    end
  end
end
