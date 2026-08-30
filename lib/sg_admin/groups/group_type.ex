defmodule SgAdmin.Groups.GroupType do
  @moduledoc """
  A named kind of `Group` (e.g. "Red", "Zona", "Ministerio"), defined per
  `Organization` so each church can name and structure its own hierarchy.
  Which types are allowed to nest under which others is expressed via
  `GroupTypeNesting`, not hardcoded here — a type may allow itself as a
  child, enabling recursive nesting like Zona-under-Zona. Whether a type may
  be created as a top-level `Group` (a direct child of the `Organization`,
  with no `parent_id`) is `allow_root?`, independent of `GroupTypeNesting`
  since a root `Group` has no parent type to check nesting rules against.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "group_types"
    repo SgAdmin.Repo

    migration_defaults settings: "nil"
  end

  actions do
    defaults [
      :read,
      :destroy,
      create: [:name, :organization_id, :allow_root?, :settings],
      update: [:name, :allow_root?, :settings]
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

    attribute :allow_root?, :boolean do
      allow_nil? false
      default false
      public? true
    end

    attribute :settings, SgAdmin.Groups.GroupTypeSettings do
      default %{}
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :organization, SgAdmin.Groups.Organization do
      allow_nil? false
    end

    has_many :allowed_child_rules, SgAdmin.Groups.GroupTypeNesting do
      source_attribute :id
      destination_attribute :parent_type_id
    end

    many_to_many :allowed_child_types, SgAdmin.Groups.GroupType do
      source_attribute_on_join_resource :parent_type_id
      destination_attribute_on_join_resource :child_type_id
      join_relationship :allowed_child_rules
    end
  end

  identities do
    identity :unique_name_per_organization, [:organization_id, :name]
  end
end
