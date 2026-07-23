defmodule SgAdmin.Groups.Activity do
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "activities"
    repo SgAdmin.Repo
  end

  actions do
    defaults [:read, :destroy, create: [:name, :zone_id, :type], update: [:name]]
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

    attribute :type, :atom do
      constraints one_of: [:small_group, :discipleship, :ministry, :event]
      allow_nil? false
      default :small_group
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :zone, SgAdmin.Groups.Zone do
      allow_nil? false
    end

    has_many :memberships, SgAdmin.Groups.Membership do
      source_attribute :id
      destination_attribute :activity_id
    end

    has_many :meetings, SgAdmin.Groups.Meeting do
      source_attribute :id
      destination_attribute :activity_id
    end

    has_many :leader_memberships, SgAdmin.Groups.Membership do
      source_attribute :id
      destination_attribute :activity_id
      filter expr(role == :leader)
    end

    many_to_many :leaders, SgAdmin.Accounts.Profile do
      source_attribute_on_join_resource :activity_id
      destination_attribute_on_join_resource :profile_id
      join_relationship :leader_memberships
    end
  end
end
