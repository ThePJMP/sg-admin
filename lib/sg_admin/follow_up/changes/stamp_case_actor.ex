defmodule SgAdmin.FollowUp.Changes.StampCaseActor do
  @moduledoc "Sets `field` to the actor's profile id (no-op when the actor has no profile)."
  use Ash.Resource.Change

  alias SgAdmin.Accounts.Checks.ActorProfile

  @impl true
  def change(changeset, opts, context) do
    case ActorProfile.id(context.actor) do
      nil -> changeset
      profile_id -> Ash.Changeset.force_change_attribute(changeset, opts[:field], profile_id)
    end
  end
end
