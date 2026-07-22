defmodule SgAdmin.Groups.ZoneLeader do
  @moduledoc """
  Join resource: assigns a `Profile` as a leader (encargado) of a `Zone`.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "zone_leaders"
    repo SgAdmin.Repo
  end

  actions do
    defaults [:read, :destroy, create: [:profile_id, :zone_id]]
  end

  policies do
    bypass SgAdmin.Groups.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    timestamps()
  end

  relationships do
    belongs_to :profile, SgAdmin.Accounts.Profile do
      allow_nil? false
      primary_key? true
    end

    belongs_to :zone, SgAdmin.Groups.Zone do
      allow_nil? false
      primary_key? true
    end
  end

  identities do
    identity :unique_profile_zone, [:profile_id, :zone_id]
  end
end
