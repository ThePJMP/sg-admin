defmodule SgAdmin.Groups.Title do
  @moduledoc """
  A named church office (e.g. "Anciano", "Diácono"), defined per
  `Organization`. A `Profile` holding a `Title` is expressed via
  `ProfileTitle`, which also records the `Group` (if any) the office was
  granted at — the same person can hold the same `Title` at multiple
  scopes (e.g. "Anciano" at the organization level and, independently, at
  a specific Red).
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "titles"
    repo SgAdmin.Repo
  end

  actions do
    defaults [
      :read,
      :destroy,
      create: [:name, :organization_id],
      update: [:name]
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
      authorize_if SgAdmin.Groups.Checks.ActorIsAdmin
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
    end

    has_many :profile_titles, SgAdmin.Groups.ProfileTitle
  end

  identities do
    identity :unique_name_per_organization, [:organization_id, :name]
  end
end
