defmodule SgAdmin.Accounts.Profile do
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Accounts,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshArchival.Resource, AshPaperTrail.Resource]

  postgres do
    table "profiles"
    repo SgAdmin.Repo

    identity_wheres_to_sql unique_user: "user_id IS NOT NULL AND archived_at IS NULL"
  end

  # Soft-archive instead of destroy (design_handoff_admin/PLAN.md Etapa 2c).
  # Archiving/unarchiving a profile with a linked `User` suspends/restores
  # that user's access — see `Changes.SetLinkedUserSuspended` and §4.
  archive do
    exclude_read_actions [:all_including_archived, :archived]
    exclude_destroy_actions [:delete_permanently]
  end

  # Registro de auditoría (design_handoff_admin §8, PLAN.md Etapa 9): altas,
  # cambios de datos, vínculo de usuario, archivado y fusiones.
  paper_trail do
    change_tracking_mode :changes_only
    store_action_name? true
    ignore_attributes [:inserted_at, :updated_at]
    reference_source? false
    belongs_to_actor :user, SgAdmin.Accounts.User, domain: SgAdmin.Accounts
  end

  actions do
    defaults [:read]

    destroy :destroy do
      require_atomic? false
      change {SgAdmin.Accounts.Changes.SetLinkedUserSuspended, suspended?: true}
    end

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

      validate present(:first_name), message: "es obligatorio"
      validate present(:paternal_last_name), message: "es obligatorio"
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
      validate present(:first_name), message: "es obligatorio"
      validate present(:paternal_last_name), message: "es obligatorio"
      change SgAdmin.Accounts.Changes.ComposeFullName
    end

    update :link_user do
      description """
      Hangs an existing login `User` off this ficha (`design_handoff_admin`
      §4, PLAN.md Etapa 6). One ficha per user is enforced by the
      `unique_user` identity. Admin only — see policies.
      """

      accept [:user_id]
    end

    update :merge_into do
      description """
      Fusión de duplicados (`design_handoff_admin` §6, PLAN.md Etapa 11):
      mueve todo el historial de esta ficha (asistencias, membresías, notas,
      cargos, contactos) a la ficha `target_id`, resuelve las colisiones y
      archiva esta ficha con su rastro intacto. Caso simple solamente —
      falla si cualquiera de las dos tiene un `User` vinculado (§4). Admin
      only. Una transacción.
      """

      accept []
      require_atomic? false
      transaction? true

      argument :target_id, :uuid, allow_nil?: false

      validate SgAdmin.Accounts.Validations.MergeableProfiles

      change SgAdmin.Accounts.Changes.MergeProfileInto
      change set_attribute(:archived_at, &DateTime.utc_now/0)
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

    read :all_including_archived do
      description "Both active and archived profiles — for the admin \"Todos\" segment."
      pagination keyset?: true, offset?: true, countable: true, required?: false
    end

    read :archived do
      filter expr(not is_nil(archived_at))
    end

    update :unarchive do
      require_atomic? false
      change set_attribute(:archived_at, nil)
      change {SgAdmin.Accounts.Changes.SetLinkedUserSuspended, suspended?: false}
      atomic_upgrade_with :archived
    end

    destroy :delete_permanently do
      description "Hard delete, bypassing archival."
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

    policy action([:link_user, :merge_into]) do
      authorize_if SgAdmin.Groups.Checks.ActorIsAdmin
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

    timestamps()
  end

  relationships do
    belongs_to :user, SgAdmin.Accounts.User

    has_many :memberships, SgAdmin.Groups.Membership do
      destination_attribute :profile_id
    end

    has_many :attendances, SgAdmin.Groups.Attendance do
      destination_attribute :profile_id
    end
  end

  calculations do
    # Read-only mirror of `User.admin` — system-administration authority lives
    # on the credential, not the person. `false` when there is no linked user.
    calculate :admin, :boolean, expr(if(is_nil(user_id), false, user.admin))
  end

  aggregates do
    # "Última asistencia" column in the admin people table
    # (design_handoff_admin §3): most recent week with a present/justified
    # mark in any group.
    max :last_attendance_week, [:attendances, :meeting], :week_date do
      join_filter :attendances, expr(status in [:present, :justified])
    end
  end

  identities do
    identity :unique_user, [:user_id], where: expr(not is_nil(user_id) and is_nil(archived_at))
  end
end
