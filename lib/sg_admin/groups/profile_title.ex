defmodule SgAdmin.Groups.ProfileTitle do
  @moduledoc """
  Grants a `Title` (e.g. "Anciano") to a `Profile`, optionally scoped to a
  `Group` — `scope_group_id: nil` means the title is held at the
  organization level, otherwise it's held specifically at that `Group`
  (e.g. "Anciano de Red Juvenil"). A `Profile` can hold the same `Title` at
  several scopes independently (see `unique_profile_title_scope` below),
  and holding a `Title` is fully independent of any `Membership.role` —
  a person can be a `Membership` `:leader` of one group and separately
  hold the "Anciano" `Title` at another scope, with no conflict.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshPaperTrail.Resource]

  postgres do
    table "profile_titles"
    repo SgAdmin.Repo

    references do
      reference :scope_group, on_delete: :nilify
      reference :title, on_delete: :delete
    end
  end

  # Registro de auditoría (design_handoff_admin §8, PLAN.md Etapa 9): a quién
  # se le concedió o revocó un cargo y en qué ámbito.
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
      create: [:profile_id, :title_id, :scope_group_id]
    ]

    update :reassign_to do
      description "Moves this title grant to another Profile during a duplicate merge (`SgAdmin.Accounts.Profile.merge_into`). Same-title/scope collisions are dropped by the merge before this runs."
      accept []
      require_atomic? false
      argument :profile_id, :uuid, allow_nil?: false
      change set_attribute(:profile_id, arg(:profile_id))
    end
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
    belongs_to :profile, SgAdmin.Accounts.Profile do
      allow_nil? false
    end

    belongs_to :title, SgAdmin.Groups.Title do
      allow_nil? false
    end

    belongs_to :scope_group, SgAdmin.Groups.Group do
      allow_nil? true
    end
  end

  identities do
    identity :unique_profile_title_scope, [:profile_id, :title_id, :scope_group_id] do
      nils_distinct? false
    end
  end
end
