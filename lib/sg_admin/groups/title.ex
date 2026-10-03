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
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshArchival.Resource, AshPaperTrail.Resource]

  postgres do
    table "titles"
    repo SgAdmin.Repo

    identity_wheres_to_sql unique_name_per_organization: "archived_at IS NULL"
  end

  # Soft-archive instead of destroy (design_handoff_admin/PLAN.md Etapa 2).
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
      create: [:name, :organization_id],
      update: [:name]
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

    timestamps()
  end

  relationships do
    belongs_to :organization, SgAdmin.Groups.Organization do
      allow_nil? false
    end

    has_many :profile_titles, SgAdmin.Groups.ProfileTitle
  end

  identities do
    identity :unique_name_per_organization, [:organization_id, :name],
      where: expr(is_nil(archived_at))
  end
end
