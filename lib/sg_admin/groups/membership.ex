defmodule SgAdmin.Groups.Membership do
  @moduledoc """
  Unifies what used to be `Member` and `GroupLeader`: a `Profile`'s
  relationship to an `Activity`, with a `role` (`:member` or `:leader`) and
  an `active` flag. One row per profile per activity — role changes happen
  via `:update`, not by creating a second row (see `unique_profile_activity`
  below).
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "memberships"
    repo SgAdmin.Repo
  end

  actions do
    defaults [
      :read,
      :destroy,
      create: [:role, :active, :profile_id, :activity_id],
      update: [:role, :active]
    ]
  end

  policies do
    bypass SgAdmin.Groups.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if {SgAdmin.Groups.Checks.ActorManagesVia,
                    paths: [
                      [:activity, :leaders],
                      [:activity, :zone, :leaders],
                      [:activity, :zone, :network, :leaders]
                    ]}
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :role, :atom do
      constraints one_of: [:member, :leader]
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

    belongs_to :activity, SgAdmin.Groups.Activity do
      allow_nil? false
      source_attribute :activity_id
      destination_attribute :id
    end
  end

  identities do
    identity :unique_profile_activity, [:profile_id, :activity_id]
  end
end
