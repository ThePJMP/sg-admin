defmodule SgAdmin.Groups.Checks.ActorManagesNetwork do
  @moduledoc """
  Filter check: true for `Network` records where the actor's `Profile` is a
  network leader (encargado de red) of that network.
  """
  use Ash.Policy.FilterCheck

  def describe(_opts), do: "actor's profile is a leader of this network"

  def filter(actor, _authorizer, _opts) do
    profile_id = SgAdmin.Groups.Checks.ActorProfile.id(actor)
    expr(exists(leaders, id == ^profile_id))
  end
end
