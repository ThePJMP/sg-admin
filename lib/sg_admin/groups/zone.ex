defmodule SgAdmin.Groups.Zone do
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "zones"
    repo SgAdmin.Repo
  end

  actions do
    defaults [:read, :destroy, create: [:name, :network_id], update: [:name]]
  end

  policies do
    bypass SgAdmin.Groups.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action_type([:update, :destroy]) do
      authorize_if {SgAdmin.Groups.Checks.ActorManagesVia,
                    paths: [[:leaders], [:network, :leaders]]}
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string do
      allow_nil? false
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :network, SgAdmin.Groups.Network do
      allow_nil? false
    end

    has_many :groups, SgAdmin.Groups.Group
    has_many :activities, SgAdmin.Groups.Activity

    many_to_many :leaders, SgAdmin.Accounts.Profile do
      through SgAdmin.Groups.ZoneLeader
      source_attribute_on_join_resource :zone_id
      destination_attribute_on_join_resource :profile_id
    end
  end
end
