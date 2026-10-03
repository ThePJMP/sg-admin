defmodule SgAdmin.FollowUp.Changes.AppendCriterionPosition do
  @moduledoc "Backs `ClosureCriterion.create` — a new criterion goes last in its track."
  use Ash.Resource.Change
  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      track_id = Ash.Changeset.get_attribute(changeset, :track_id)

      next =
        SgAdmin.FollowUp.ClosureCriterion
        |> Ash.Query.for_read(:all_including_archived)
        |> Ash.Query.filter(track_id == ^track_id)
        |> Ash.max(:position, authorize?: false)
        |> case do
          {:ok, nil} -> 0
          {:ok, max} -> max + 1
        end

      Ash.Changeset.force_change_attribute(changeset, :position, next)
    end)
  end
end
