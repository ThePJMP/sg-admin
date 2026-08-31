defmodule SgAdmin.Groups.Changes.StampContactAuthor do
  @moduledoc """
  Records *who* logged an `AttendanceContact`, from the actor's `Profile` —
  the leader who made the call, distinct from `profile_id` (the person they
  contacted). No-ops when the actor has no profile.
  """
  use Ash.Resource.Change

  alias SgAdmin.Groups.Checks.ActorProfile

  @impl true
  def change(changeset, _opts, context) do
    case ActorProfile.id(context.actor) do
      nil -> changeset
      profile_id -> Ash.Changeset.force_change_attribute(changeset, :by_profile_id, profile_id)
    end
  end
end
