defmodule SgAdmin.FollowUp.Changes.ClearOtherAbsenceFollowups do
  @moduledoc """
  Backs `FollowUpTrack.set_absence_followup` — at most one track per
  organization receives the cases opened from Alertas, so marking this one
  clears the flag on its siblings.
  """
  use Ash.Resource.Change
  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, track ->
      SgAdmin.FollowUp.FollowUpTrack
      |> Ash.Query.filter(
        organization_id == ^track.organization_id and id != ^track.id and
          absence_followup? == true
      )
      |> Ash.read!(authorize?: false)
      |> Enum.each(&SgAdmin.FollowUp.clear_absence_followup!(&1, authorize?: false))

      {:ok, track}
    end)
  end
end
