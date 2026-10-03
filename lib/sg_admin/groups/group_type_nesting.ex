defmodule SgAdmin.Groups.GroupTypeNesting do
  @moduledoc """
  Join resource: a `GroupType` (`parent_type`) is allowed to have direct
  children of another `GroupType` (`child_type`). `parent_type_id` and
  `child_type_id` may be equal — self-nesting (e.g. Zona under Zona) is
  allowed if an admin configures it.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "group_type_nestings"
    repo SgAdmin.Repo
  end

  actions do
    defaults [
      :read,
      :destroy,
      create: [:parent_type_id, :child_type_id]
    ]
  end

  policies do
    bypass SgAdmin.Accounts.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action_type([:create, :destroy]) do
      authorize_if SgAdmin.Accounts.Checks.ActorIsAdmin
    end
  end

  attributes do
    uuid_primary_key :id

    timestamps()
  end

  relationships do
    belongs_to :parent_type, SgAdmin.Groups.GroupType do
      allow_nil? false
      source_attribute :parent_type_id
      destination_attribute :id
    end

    belongs_to :child_type, SgAdmin.Groups.GroupType do
      allow_nil? false
      source_attribute :child_type_id
      destination_attribute :id
    end
  end

  identities do
    identity :unique_nesting_rule, [:parent_type_id, :child_type_id]
  end
end
