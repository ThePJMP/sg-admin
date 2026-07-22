defmodule SgAdmin.Groups.Checks.ActorManagesVia do
  @moduledoc """
  Filter check: true when the actor's `Profile` is a leader reachable from
  the record via any of the given relationship paths, each ending at a
  `leaders` many-to-many relationship. Encodes the hierarchy cascade
  (network leadership implies zone and group access, etc.) as data instead
  of duplicating the cascade in a check module per resource:

      policy action_type([:update, :destroy]) do
        authorize_if {ActorManagesVia, paths: [
          [:leaders],
          [:zone, :leaders],
          [:zone, :network, :leaders]
        ]}
      end
  """
  use Ash.Policy.FilterCheck

  def describe(opts) do
    paths = Enum.map_join(opts[:paths], " or ", &Enum.join(&1, "."))
    "actor's profile is a leader via #{paths}"
  end

  def filter(actor, _authorizer, opts) do
    profile_id = SgAdmin.Groups.Checks.ActorProfile.id(actor)

    opts[:paths]
    |> Enum.map(fn path -> expr(exists(^path, id == ^profile_id)) end)
    |> Enum.reduce(fn expr, acc -> expr(^acc or ^expr) end)
  end
end
