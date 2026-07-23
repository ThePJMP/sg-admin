defmodule SgAdmin.Groups.Group do
  @moduledoc """
  A node in the church's group hierarchy: networks, zones, small groups,
  discipleship groups, ministries, events — anything with members and
  leaders. Self-referencing via `parent_id` (nullable) so nesting depth is
  whatever the data says it is, not a fixed 3-level chain: a `:ministry` can
  be a standalone top-level `Group` with no parent, while a `:small_group`
  might sit under a `:zone` under a `:network`.

  Supersedes the separate `Network`/`Zone`/`Activity` resources (and their
  `network_leaders`/`zone_leaders` join tables), which existed because
  Network/Zone weren't originally expected to need the same leader/role
  richness `Activity` had via `Membership`. See `SgAdmin.Groups.Membership`.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "groups"
    repo SgAdmin.Repo

    references do
      reference :parent, on_delete: :nilify
    end
  end

  actions do
    defaults [
      :read,
      :destroy,
      create: [:name, :type, :organization_id, :parent_id],
      update: [:name, :type]
    ]
  end

  policies do
    bypass SgAdmin.Groups.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action_type([:update, :destroy]) do
      authorize_if {SgAdmin.Groups.Checks.ActorManagesGroupRecursively, []}
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string do
      allow_nil? false
      public? true
    end

    attribute :type, :atom do
      constraints one_of: [:network, :zone, :small_group, :discipleship, :ministry, :event]
      allow_nil? false
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :organization, SgAdmin.Groups.Organization do
      allow_nil? false
    end

    belongs_to :parent, SgAdmin.Groups.Group do
      allow_nil? true
    end

    has_many :children, SgAdmin.Groups.Group do
      source_attribute :id
      destination_attribute :parent_id
    end

    has_many :memberships, SgAdmin.Groups.Membership do
      source_attribute :id
      destination_attribute :group_id
    end

    has_many :meetings, SgAdmin.Groups.Meeting do
      source_attribute :id
      destination_attribute :group_id
    end

    has_many :leader_memberships, SgAdmin.Groups.Membership do
      source_attribute :id
      destination_attribute :group_id
      filter expr(role in [:leader, :sub_leader, :coordinator])
    end

    many_to_many :leaders, SgAdmin.Accounts.Profile do
      source_attribute_on_join_resource :group_id
      destination_attribute_on_join_resource :profile_id
      join_relationship :leader_memberships
    end
  end
end
