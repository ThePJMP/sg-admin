defmodule SgAdmin.Accounts.Household do
  @moduledoc """
  A family unit (`design_handoff_asistencia/ETAPA_9.md` §9c) — no group-tree
  semantics of its own, just people who live together. Lives in `Accounts`,
  not `Groups`: purely a people concern. Visible/editable by whoever
  manages the groups of any current member
  (`Checks.ActorManagesHouseholdMembers`), or admin. Membership is edited
  from the `Profile` side (`Profile.join_household`/`leave_household`) —
  `Household` itself only tracks its own name.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Accounts,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "households"
    repo SgAdmin.Repo

    references do
      reference :organization, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy, update: [:name]]

    create :create do
      description "Starts a household with one founding member (the 'agregar a hogar' flow in ProfileLive)."
      accept [:name]
      argument :profile_id, :uuid, allow_nil?: false
      change SgAdmin.Accounts.Changes.SetHouseholdOrganization
      change SgAdmin.Accounts.Changes.AddFoundingHouseholdMember
    end
  end

  policies do
    bypass SgAdmin.Accounts.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if SgAdmin.Accounts.Checks.ActorManagesHouseholdMembers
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
    belongs_to :organization, SgAdmin.Groups.Organization do
      allow_nil? false
      public? true
    end

    has_many :members, SgAdmin.Accounts.Profile do
      destination_attribute :household_id
      public? true
    end
  end
end
