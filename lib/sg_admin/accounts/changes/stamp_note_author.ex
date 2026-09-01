defmodule SgAdmin.Accounts.Changes.StampNoteAuthor do
  @moduledoc """
  Records who wrote a `ProfileNote`, from the actor's `Profile`. No-ops when
  the actor has no profile.
  """
  use Ash.Resource.Change

  alias SgAdmin.Groups.Checks.ActorProfile

  @impl true
  def change(changeset, _opts, context) do
    case ActorProfile.id(context.actor) do
      nil ->
        changeset

      profile_id ->
        Ash.Changeset.force_change_attribute(changeset, :author_profile_id, profile_id)
    end
  end
end
