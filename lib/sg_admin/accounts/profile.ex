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
    defaults [:read, :destroy]

    create :create do
      accept [
        :first_name,
        :paternal_last_name,
        :maternal_last_name,
        :phone,
        :date_of_birth,
        :occupation,
        :address,
        :user_id
      ]

      validate present([:first_name, :paternal_last_name])
      change SgAdmin.Accounts.Changes.ComposeFullName
    end

    update :update do
      accept [
        :first_name,
        :paternal_last_name,
        :maternal_last_name,
        :phone,
        :date_of_birth,
        :occupation,
        :address
      ]

      require_atomic? false
      validate present([:first_name, :paternal_last_name])
      change SgAdmin.Accounts.Changes.ComposeFullName
    end

    update :set_admin do
      accept [:admin]
    end

    create :create_roster_member do
      description "Creates a Profile with no linked User — a roster-only person added directly from an activity's member list."
      accept [:first_name, :paternal_last_name, :maternal_last_name, :phone]
      validate present(:first_name)
      change SgAdmin.Accounts.Changes.ComposeFullName
    end

    read :get_for_detail do
      description "Fetches a single Profile for the full profile-detail view, gated to admins, the profile's own linked user, and leaders managing a group the profile belongs to."
      argument :id, :uuid, allow_nil?: false
      get? true
      filter expr(id == ^arg(:id))
    end
  end

  policies do
    bypass SgAdmin.Groups.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action([:get_for_detail, :update]) do
      authorize_if relates_to_actor_via(:user)
      authorize_if SgAdmin.Groups.Checks.ActorManagesProfileGroups
    end

    policy action(:create_roster_member) do
      authorize_if actor_present()
    end

    policy action([:create, :destroy]) do
      authorize_if relates_to_actor_via(:user)
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string do
      allow_nil? false
      public? true
    end

    attribute :first_name, :string do
      public? true
    end

    attribute :paternal_last_name, :string do
      public? true
    end

    attribute :maternal_last_name, :string do
      public? true
    end

    attribute :date_of_birth, :date do
      public? true
    end

    attribute :occupation, :string do
      public? true
    end

    attribute :address, :string do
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
