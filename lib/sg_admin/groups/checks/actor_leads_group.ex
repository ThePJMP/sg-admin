defmodule SgAdmin.Groups.Checks.ActorLeadsGroup do
  @moduledoc """
  Filter check: true for `Group` records where the actor's `Profile` is a
  group leader of that group, a zone leader (encargado de zona) of its
  zone, or a network leader (encargado de red) of its zone's network —
  higher-level leadership cascades down to all groups it contains.
  """
  use Ash.Policy.FilterCheck

  def describe(_opts), do: "actor's profile leads this group, its zone, or its network"

  def filter(actor, _authorizer, _opts) do
    profile_id = SgAdmin.Groups.Checks.ActorProfile.id(actor)

    expr(
      exists(leaders, id == ^profile_id) or
        exists(zone.leaders, id == ^profile_id) or
        exists(zone.network.leaders, id == ^profile_id)
    )
  end
end
