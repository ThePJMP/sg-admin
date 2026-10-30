defmodule SgAdmin.FollowUp.Changes.CancelStageTasks do
  @moduledoc """
  For `FollowUpCase.undo_capture`: the case is about to be deleted, and the
  template tasks it generated would otherwise stay pending with no case
  (`follow_up_case_id` is nilified on delete).
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      SgAdmin.FollowUp.StageTasks.cancel_pending(changeset.data)
      changeset
    end)
  end
end
