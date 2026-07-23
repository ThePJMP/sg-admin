defmodule SgAdmin.Groups.GroupLeader do
  @moduledoc """
  Join resource: assigns a `Profile` as a leader of an `Activity`.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "group_leaders"
    repo SgAdmin.Repo
  end

  actions do
    defaults [:read, :destroy, create: [:profile_id, :activity_id]]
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

    belongs_to :activity, SgAdmin.Groups.Activity do
      allow_nil? false
      primary_key? true
      source_attribute :activity_id
      destination_attribute :id
    end
  end

  identities do
    identity :unique_profile_activity, [:profile_id, :activity_id]
  end
end
