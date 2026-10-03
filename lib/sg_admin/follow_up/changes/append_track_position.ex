defmodule SgAdmin.FollowUp.Changes.AppendTrackPosition do
  @moduledoc """
  Backs `FollowUpTrack.create` — a new track goes last in its organization
  (`position` = current max + 1, archived rows included).
  """
  use Ash.Resource.Change
  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      organization_id = Ash.Changeset.get_attribute(changeset, :organization_id)

      next =
        SgAdmin.FollowUp.FollowUpTrack
        |> Ash.Query.for_read(:all_including_archived)
        |> Ash.Query.filter(organization_id == ^organization_id)
        |> Ash.max(:position, authorize?: false)
        |> case do
          {:ok, nil} -> 0
          {:ok, max} -> max + 1
        end

      Ash.Changeset.force_change_attribute(changeset, :position, next)
    end)
  end
end
