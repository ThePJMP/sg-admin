defmodule SgAdmin.FollowUp.Changes.DemoteOtherInitialStages do
  @moduledoc """
  Backs `ConsolidationStage.set_kind` — a track has one `:initial` stage, so
  marking this one demotes its sibling first (before the write, so the
  partial unique index never sees two).
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    if Ash.Changeset.get_attribute(changeset, :kind) == :initial do
      Ash.Changeset.before_action(changeset, fn changeset ->
        track_id = changeset.data.track_id

        track_id
        |> SgAdmin.FollowUp.list_track_stages!(authorize?: false)
        |> Enum.filter(&(&1.kind == :initial and &1.id != changeset.data.id))
        |> Enum.each(&SgAdmin.FollowUp.demote_initial_stage!(&1, authorize?: false))

        changeset
      end)
    else
      changeset
    end
  end
end
