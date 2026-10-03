defmodule SgAdmin.FollowUp.Changes.StampActivityAuthor do
  @moduledoc """
  Records who created this `Activity`, from the actor's `Profile` — distinct
  from `assigned_to_id`, who it's for. No-ops when the actor has no profile
  (e.g. seeds).
  """
  use Ash.Resource.Change

  alias SgAdmin.Accounts.Checks.ActorProfile

  @impl true
  def change(changeset, _opts, context) do
    case ActorProfile.id(context.actor) do
      nil -> changeset
      profile_id -> Ash.Changeset.force_change_attribute(changeset, :created_by_id, profile_id)
    end
  end
end
