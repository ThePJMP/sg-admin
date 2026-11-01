defmodule SgAdmin.FollowUp.Changes.InitialIfFirstStage do
  @moduledoc """
  Backs `ConsolidationStage.create` — the first active stage of a track is its
  `:initial` one, so a track never exists without an entry point.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      track_id = Ash.Changeset.get_attribute(changeset, :track_id)

      case SgAdmin.FollowUp.list_track_stages!(track_id, authorize?: false) do
        [] -> Ash.Changeset.force_change_attribute(changeset, :kind, :initial)
        _ -> changeset
      end
    end)
  end
end
