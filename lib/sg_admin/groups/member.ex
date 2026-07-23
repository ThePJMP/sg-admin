defmodule SgAdmin.Groups.Member do
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "members"
    repo SgAdmin.Repo
  end

  actions do
    defaults [
      :read,
      :destroy,
      create: [:name, :phone, :email, :active, :activity_id],
      update: [:name, :phone, :email, :active]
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

    attribute :name, :string do
      allow_nil? false
      public? true
    end

    attribute :phone, :string do
      public? true
    end

    attribute :email, :string do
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
    belongs_to :activity, SgAdmin.Groups.Activity do
      allow_nil? false
      source_attribute :activity_id
      destination_attribute :id
    end
  end
end
