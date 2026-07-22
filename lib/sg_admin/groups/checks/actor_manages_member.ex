defmodule SgAdmin.Groups.Checks.ActorManagesMember do
  @moduledoc """
  Filter check: true for `Member` records where the actor's `Profile` leads
  the member's group, zone, or network (cascading down the hierarchy, same
  as `ActorLeadsGroup` but one relationship deeper).
  """
  use Ash.Policy.FilterCheck

  def describe(_opts), do: "actor's profile leads this member's group, zone, or network"

  def filter(actor, _authorizer, _opts) do
    profile_id = SgAdmin.Groups.Checks.ActorProfile.id(actor)

    expr(
      exists(group.leaders, id == ^profile_id) or
        exists(group.zone.leaders, id == ^profile_id) or
        exists(group.zone.network.leaders, id == ^profile_id)
    )
  end
end
