defmodule SgAdmin.Accounts.Profile do
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Accounts,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "profiles"
    repo SgAdmin.Repo

    identity_wheres_to_sql unique_user: "user_id IS NOT NULL"
  end

  actions do
    defaults [
      :read,
      :destroy,
      create: [:name, :phone, :admin, :user_id],
      update: [:name, :phone, :admin]
    ]

    create :create_roster_member do
      description "Creates a Profile with no linked User — a roster-only person added directly from an activity's member list."
      accept [:name, :phone]
    end
  end

  policies do
    bypass SgAdmin.Groups.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action(:create_roster_member) do
      authorize_if actor_present()
    end

    policy action([:create, :update, :destroy]) do
      authorize_if relates_to_actor_via(:user)
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string do
      allow_nil? false
      public? true
    end

    attribute :phone, :string do
      public? true
    end

    attribute :admin, :boolean do
      allow_nil? false
      default false
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :user, SgAdmin.Accounts.User
  end

  identities do
    identity :unique_user, [:user_id], where: expr(not is_nil(user_id))
  end
end
