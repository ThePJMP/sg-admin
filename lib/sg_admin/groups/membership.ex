defmodule SgAdmin.Groups.Membership do
  @moduledoc """
  Unifies what used to be `Member` and `GroupLeader` (and later,
  `NetworkLeader`/`ZoneLeader`): a `Profile`'s relationship to a `Group` —
  network, zone, small group, ministry, whatever — with a `role`
  (`:member`, `:sub_leader`, `:leader`, or `:coordinator`) and an `active`
  flag. One row per profile per group — role changes happen via `:update`,
  not by creating a second row (see `unique_profile_group` below). Any role
  is valid at any group type; there's no per-level restriction.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "memberships"
    repo SgAdmin.Repo

    references do
      reference :group, on_delete: :delete
    end
  end

  actions do
    defaults [
      :read,
      :destroy,
      create: [:role, :active, :profile_id, :group_id],
      update: [:role, :active]
    ]
  end

  policies do
    bypass SgAdmin.Groups.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if SgAdmin.Groups.Checks.ActorManagesMembershipGroup
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if SgAdmin.Groups.Checks.ActorManagesGroupRecursively
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :role, :atom do
      constraints one_of: [:member, :sub_leader, :leader, :coordinator]
      allow_nil? false
      default :member
      public? true
    end

    attribute :active, :boolean do
      allow_nil? false
      default true
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :profile, SgAdmin.Accounts.Profile do
      allow_nil? false
    end

    belongs_to :group, SgAdmin.Groups.Group do
      allow_nil? false
      source_attribute :group_id
      destination_attribute :id
    end
  end

  identities do
    identity :unique_profile_group, [:profile_id, :group_id]
  end
end
