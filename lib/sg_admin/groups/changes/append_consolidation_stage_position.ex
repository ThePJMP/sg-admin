defmodule SgAdmin.Groups.Changes.AppendConsolidationStagePosition do
  @moduledoc """
  Backs `ConsolidationStage.create` — a new stage goes to the end of its
  organization's funnel (`position` = current max + 1, archived rows
  included so restoring one never collides with a newer stage).
  """
  use Ash.Resource.Change
  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      organization_id = Ash.Changeset.get_attribute(changeset, :organization_id)

      next =
        SgAdmin.Groups.ConsolidationStage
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
