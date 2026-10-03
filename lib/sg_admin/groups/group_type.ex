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
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshArchival.Resource, AshPaperTrail.Resource]

  postgres do
    table "group_types"
    repo SgAdmin.Repo

    migration_defaults settings: "nil"

    identity_wheres_to_sql unique_name_per_organization: "archived_at IS NULL"
  end

  # Soft-archive instead of destroy (design_handoff_admin/PLAN.md Etapa 2).
  # `:destroy` archives; `:delete_permanently` really deletes (only exposed
  # from a detail page's destructive zone).
  archive do
    exclude_read_actions [:all_including_archived, :archived]
    exclude_destroy_actions [:delete_permanently]
  end

  # Registro de auditoría (design_handoff_admin §8, PLAN.md Etapa 9).
  paper_trail do
    change_tracking_mode :changes_only
    store_action_name? true
    ignore_attributes [:inserted_at, :updated_at]
    reference_source? false
    belongs_to_actor :user, SgAdmin.Accounts.User, domain: SgAdmin.Accounts
  end

  actions do
    defaults [
      :read,
      :destroy,
      create: [:name, :organization_id, :allow_root?, :settings],
      update: [:name, :allow_root?, :settings]
    ]

    read :all_including_archived do
      description "Both active and archived rows — for the admin \"Todos\" segment."
      pagination keyset?: true, offset?: true, countable: true, required?: false
    end

    read :archived do
      filter expr(not is_nil(archived_at))
    end

    update :unarchive do
      change set_attribute(:archived_at, nil)
      atomic_upgrade_with :archived
    end

    destroy :delete_permanently do
      description "Hard delete, bypassing archival."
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
      authorize_if SgAdmin.Accounts.Checks.ActorIsAdmin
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

    has_many :groups, SgAdmin.Groups.Group do
      destination_attribute :group_type_id
    end

    has_many :reporting_events, SgAdmin.Groups.Event do
      destination_attribute :reporting_group_type_id
    end
  end

  aggregates do
    # Admin table columns (design_handoff_admin §3). Both filter out archived
    # rows explicitly — the related resources have no `base_filter` (PLAN.md
    # Etapa 2), so a bare count would include archived ones.
    count :groups_count, :groups do
      filter expr(is_nil(archived_at))
    end

    count :reporting_events_count, :reporting_events do
      filter expr(is_nil(archived_at))
    end
  end

  identities do
    # Archived rows free up their name (no base_filter — see PLAN.md Etapa 2).
    identity :unique_name_per_organization, [:organization_id, :name],
      where: expr(is_nil(archived_at))
  end
end
