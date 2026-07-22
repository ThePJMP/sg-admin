defmodule SgAdmin.Groups.Checks.ActorManagesZone do
  @moduledoc """
  Filter check: true for `Zone` records where the actor's `Profile` is a
  zone leader (encargado de zona) of that zone, or a network leader
  (encargado de red) of the zone's network — network leadership cascades
  down to all of its zones.
  """
  use Ash.Policy.FilterCheck

  def describe(_opts), do: "actor's profile leads this zone or its network"

  def filter(actor, _authorizer, _opts) do
    profile_id = SgAdmin.Groups.Checks.ActorProfile.id(actor)
    expr(exists(leaders, id == ^profile_id) or exists(network.leaders, id == ^profile_id))
  end
end
