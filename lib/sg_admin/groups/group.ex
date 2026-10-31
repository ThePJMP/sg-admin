defmodule SgAdmin.Groups.Group do
  @moduledoc """
  A node in the church's group hierarchy: networks, zones, small groups,
  discipleship groups, ministries, events — anything with members and
  leaders. Self-referencing via `parent_id` (nullable) so nesting depth is
  whatever the data says it is, not a fixed 3-level chain: a standalone
  `Group` can have no parent, while another might sit several levels deep.

  Which kind of node a `Group` is comes from its `group_type` (a
  per-`Organization`, admin-defined `GroupType`), not a hardcoded atom. Which
  types may nest under which others is expressed via `GroupTypeNesting` and
  enforced by `SgAdmin.Groups.Validations.GroupTypeAllowedUnderParent`.

  Supersedes the separate `Network`/`Zone`/`Activity` resources (and their
  `network_leaders`/`zone_leaders` join tables), which existed because
  Network/Zone weren't originally expected to need the same leader/role
  richness `Activity` had via `Membership`. See `SgAdmin.Groups.Membership`.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshArchival.Resource, AshPaperTrail.Resource]

  postgres do
    table "groups"
    repo SgAdmin.Repo

    identity_wheres_to_sql unique_signup_token: "public_signup_token IS NOT NULL"

    references do
      reference :parent, on_delete: :nilify
    end
  end

  # El token del enlace de alta pública solo lo ve quien maneja el grupo.
  field_policies do
    field_policy :public_signup_token do
      authorize_if SgAdmin.Accounts.Checks.ActorIsAdmin
      authorize_if SgAdmin.Groups.Checks.ActorManagesGroup
    end

    field_policy :* do
      authorize_if always()
    end
  end

  # Soft-archive instead of destroy (design_handoff_admin/PLAN.md Etapa 2).
  # Archiving a group archives its whole subtree — an active child under an
  # archived parent would be orphaned in every tree view. Restoring is
  # per-node. `:destroy` on a soft-archived resource no longer fires the
  # `on_delete: :nilify` FK, so the cascade is what keeps the tree consistent.
  # TODO(Etapa 2b): add `:memberships` here once `Membership` is archival.
  archive do
    exclude_read_actions [:all_including_archived, :archived]
    exclude_destroy_actions [:delete_permanently]
    archive_related [:children]
    archive_related_authorize? false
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
    defaults [:read, :destroy]

    create :create do
      accept [:name, :group_type_id, :organization_id, :parent_id]
      change SgAdmin.Groups.Changes.EnforceSubgroupCreationSetting
    end

    update :update do
      accept [:name, :group_type_id, :parent_id]
      require_atomic? false
    end

    read :all_including_archived do
      description "Both active and archived rows — for the admin \"Todos\" segment."
      pagination keyset?: true, offset?: true, countable: true, required?: false
    end

    read :archived do
      filter expr(not is_nil(archived_at))
    end

    update :unarchive do
      # `GroupTypeAllowedUnderParent` below (action type `:update`) needs to
      # read the parent's type, which isn't atomic.
      require_atomic? false
      change set_attribute(:archived_at, nil)
      atomic_upgrade_with :archived
    end

    # Enlace de alta pública (`design_handoff_asistencia` ETAPA_9.md §5e):
    # token opaco, revocable, sin PII. `rotate` genera uno nuevo (invalida el
    # anterior); `clear` lo apaga. Sin `accept` — el valor nunca sale del
    # actor, siempre generado en el server.
    update :rotate_signup_token do
      accept []
      require_atomic? false
      change set_attribute(:public_signup_token, &SgAdmin.Groups.Group.generate_signup_token/0)
    end

    update :clear_signup_token do
      accept []
      require_atomic? false
      change set_attribute(:public_signup_token, nil)
    end

    destroy :delete_permanently do
      description "Hard delete, bypassing archival."
    end

    validations do
      validate SgAdmin.Groups.Validations.GroupTypeAllowedUnderParent do
        on [:create, :update]
      end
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
      authorize_if {SgAdmin.Groups.Checks.ActorManagesGroupRecursively, []}
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string do
      allow_nil? false
      public? true
    end

    # Alta pública (ETAPA_9.md §5e): nil = sin enlace activo. Opaco, sin PII
    # — `/signup/:token` deriva el `group_id` de aquí en el server, nunca
    # del form.
    attribute :public_signup_token, :string do
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :organization, SgAdmin.Groups.Organization do
      allow_nil? false
    end

    belongs_to :parent, SgAdmin.Groups.Group do
      allow_nil? true
    end

    belongs_to :group_type, SgAdmin.Groups.GroupType do
      allow_nil? true
    end

    has_many :children, SgAdmin.Groups.Group do
      source_attribute :id
      destination_attribute :parent_id
    end

    has_many :memberships, SgAdmin.Groups.Membership do
      source_attribute :id
      destination_attribute :group_id
    end

    has_many :meetings, SgAdmin.Groups.Meeting do
      source_attribute :id
      destination_attribute :group_id
    end

    has_many :leader_memberships, SgAdmin.Groups.Membership do
      source_attribute :id
      destination_attribute :group_id
      # Keep in sync with SgAdmin.Groups.Roles.leader_roles/0 (DSL filters need a literal).

      filter expr(
               role in [:leader, :coordinator] and active == true and
                 approval_status == :approved
             )
    end

    many_to_many :leaders, SgAdmin.Accounts.Profile do
      source_attribute_on_join_resource :group_id
      destination_attribute_on_join_resource :profile_id
      join_relationship :leader_memberships
    end
  end

  aggregates do
    # Admin table columns (design_handoff_admin §3). `Membership` is not
    # archival; excludes guests (`kind == :guest`) same as a pending/rejected
    # signup — a guest isn't a roster member yet.
    count :active_members_count, :memberships do
      filter expr(active == true and approval_status == :approved and kind == :member)
    end

    count :leaders_count, :leader_memberships
  end

  identities do
    identity :unique_signup_token, [:public_signup_token],
      where: expr(not is_nil(public_signup_token))
  end

  @doc false
  def generate_signup_token, do: Base.url_encode64(:crypto.strong_rand_bytes(16), padding: false)
end
