defmodule SgAdmin.Groups.Group do
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "groups"
    repo SgAdmin.Repo
  end

  actions do
    defaults [:read, :destroy, create: [:name, :zone_id], update: [:name]]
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
                    paths: [[:leaders], [:zone, :leaders], [:zone, :network, :leaders]]}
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
    belongs_to :zone, SgAdmin.Groups.Zone do
      allow_nil? false
    end

    has_many :members, SgAdmin.Groups.Member
    has_many :meetings, SgAdmin.Groups.Meeting

    many_to_many :leaders, SgAdmin.Accounts.Profile do
      through SgAdmin.Groups.GroupLeader
      source_attribute_on_join_resource :group_id
      destination_attribute_on_join_resource :profile_id
    end
  end
end
