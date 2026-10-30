defmodule SgAdmin.Accounts.Profile do
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Accounts,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban, AshArchival.Resource, AshPaperTrail.Resource]

  postgres do
    table "profiles"
    repo SgAdmin.Repo

    identity_wheres_to_sql unique_user: "user_id IS NOT NULL AND archived_at IS NULL"

    references do
      reference :follow_up_owner, on_delete: :nilify
      reference :household, on_delete: :nilify
    end
  end

  # Contacto: solo admin, la propia persona o quien lidera alguno de sus
  # grupos. El resto de la ficha (nombre, etc.) sigue abierta a quien tenga
  # sesión; los campos vedados llegan como `%Ash.ForbiddenField{}`.
  field_policies do
    field_policy [:phone, :address, :date_of_birth] do
      authorize_if SgAdmin.Accounts.Checks.ActorIsAdmin
      authorize_if relates_to_actor_via(:user)
      authorize_if SgAdmin.Groups.Checks.ActorManagesProfile
    end

    field_policy :* do
      authorize_if always()
    end
  end

  # Digest diario de tareas :pending vencidas (design_handoff_asistencia
  # ETAPA_9.md §5f): un trigger por Profile, no un worker plano, para
  # reutilizar el mismo patrón que `Event.generate_meeting`. `where` solo
  # filtra el opt-out (`wants_task_email?`) — la acción decide si hay algo
  # que enviar. El trigger dispara una sola vez por cada corrida del cron
  # diario, así que no hace falta un estado de "ya enviado hoy" en Profile.
  oban do
    domain SgAdmin.Accounts

    triggers do
      trigger :send_task_digest do
        action :send_task_digest
        where expr(wants_task_email? == true)
        scheduler_cron "0 6 * * *"
        worker_read_action :read
        queue :default
        worker_module_name SgAdmin.Accounts.Profile.AshOban.Worker.SendTaskDigest
        scheduler_module_name SgAdmin.Accounts.Profile.AshOban.Scheduler.SendTaskDigest
      end
    end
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
        :address,
        :wants_task_email?
      ]

      require_atomic? false
      validate present(:first_name), message: "es obligatorio"
      validate present(:paternal_last_name), message: "es obligatorio"
      change SgAdmin.Accounts.Changes.ComposeFullName
    end

    update :send_task_digest do
      description "Trigger diario (design_handoff_asistencia ETAPA_9.md §5f): envía un email con las tareas :pending vencidas asignadas a este Profile, si tiene alguna y wants_task_email? es true. No cambia ningún atributo persistido."
      accept []
      require_atomic? false
      change SgAdmin.Accounts.Changes.SendTaskDigestEmail
    end

    update :assign_follow_up_owner do
      description "Escribe (con policy) el responsable de seguimiento de esta persona. Las reglas de seguimiento — caso abierto, alcance del responsable, Activity{kind: :handoff} — las aplica `SgAdmin.FollowUp.assign_profile_owner/3`: llamar siempre por ahí."
      accept [:follow_up_owner_id]
      require_atomic? false
    end

    update :sync_follow_up_owner do
      description "Interna (ETAPA_10.md §2): refleja en el perfil el responsable del caso abierto. Sin policy a propósito — solo se llama desde `FollowUp.CaseEvents` con authorize?: false."
      accept [:follow_up_owner_id]
      require_atomic? false
    end

    update :set_photo_consent do
      description "Marca o retira el consentimiento de foto/datos (design_handoff_asistencia ETAPA_9.md §9c). Estampa photo_consent_at."
      accept [:photo_consent]
      require_atomic? false
      change SgAdmin.Accounts.Changes.StampPhotoConsent
    end

    update :join_household do
      description "Agrega esta persona a un hogar existente, con un rol opcional (jefe/cónyuge/hijo/otro)."
      accept [:household_id, :household_role]
      require_atomic? false
    end

    update :leave_household do
      description "Quita esta persona de su hogar actual."
      accept []
      require_atomic? false
      change set_attribute(:household_id, nil)
      change set_attribute(:household_role, nil)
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
      valida la fusión (admin; ninguna de las dos fichas con `User`
      vinculado, §4) y archiva esta ficha con su rastro intacto. Mover el
      historial a `target_id` lo hace `SgAdmin.ProfileMerge.run/3`, que llama
      a esta acción dentro de una transacción: fusionar siempre por ahí.
      """

      accept []
      require_atomic? false
      transaction? true

      argument :target_id, :uuid, allow_nil?: false

      validate SgAdmin.Accounts.Validations.MergeableProfiles

      change set_attribute(:archived_at, &DateTime.utc_now/0)
    end

    create :create_roster_member do
      description "Creates a Profile with no linked User — a roster-only person added directly from an activity's member list."
      accept [:first_name, :paternal_last_name, :maternal_last_name, :phone]
      argument :default_country_code, :string, allow_nil?: true
      validate present(:first_name)
      change SgAdmin.Accounts.Changes.ComposeFullName
      change SgAdmin.Accounts.Changes.NormalizePhone
    end

    create :create_public_signup do
      description """
      Alta pública sin login (`/signup/:token`, design_handoff_asistencia
      ETAPA_9.md §4/§5e/§8). Superficie mínima a propósito: nada de `admin`,
      `user_id` ni rol; el prefijo telefónico llega como argumento
      (`default_country_code`), que `PublicSignup` deriva del grupo del token
      en el server, nunca del form.

      Solo crea la ficha. Llamar siempre vía `SgAdmin.Groups.PublicSignup.register/1`,
      que añade la membresía de invitado, el caso de seguimiento y la nota
      en la misma transacción.
      """

      accept [:first_name, :paternal_last_name, :phone, :photo_consent]
      argument :default_country_code, :string, allow_nil?: true

      validate present(:first_name), message: "es obligatorio"
      validate present(:paternal_last_name), message: "es obligatorio"
      change SgAdmin.Accounts.Changes.ComposeFullName
      change SgAdmin.Accounts.Changes.NormalizePhone
      change SgAdmin.Accounts.Changes.StampPhotoConsent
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
    bypass SgAdmin.Accounts.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action([
             :get_for_detail,
             :update,
             :assign_follow_up_owner,
             :set_photo_consent,
             :join_household,
             :leave_household
           ]) do
      authorize_if relates_to_actor_via(:user)
      authorize_if SgAdmin.Groups.Checks.ActorManagesProfileGroups
    end

    policy action(:create_roster_member) do
      authorize_if actor_present()
    end

    # Sin actor por diseño (ETAPA_9.md §4): la superficie mínima ya está en
    # el propio `accept`/`argument` de la acción, no en policy.
    policy action(:create_public_signup) do
      authorize_if always()
    end

    policy action([:link_user, :merge_into]) do
      authorize_if SgAdmin.Accounts.Checks.ActorIsAdmin
    end

    policy action([:create, :destroy]) do
      authorize_if relates_to_actor_via(:user)
    end

    policy action(:send_task_digest) do
      authorize_if always()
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

    # Opt-out del digest diario de tareas vencidas (ETAPA_9.md §5f).
    attribute :wants_task_email?, :boolean do
      allow_nil? false
      default true
      public? true
    end

    # Consentimiento de foto/datos (ETAPA_9.md §9c) — estampado por
    # `Changes.StampPhotoConsent` en `set_photo_consent`, nunca a mano.
    attribute :photo_consent, :boolean do
      allow_nil? false
      default false
      public? true
    end

    attribute :photo_consent_at, :utc_datetime_usec, public?: true

    attribute :household_role, :atom do
      constraints one_of: [:head, :spouse, :child, :other]
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :user, SgAdmin.Accounts.User

    # Seguimiento (ETAPA_9.md §2): quien lleva el caso de esta persona.
    belongs_to :follow_up_owner, SgAdmin.Accounts.Profile do
      allow_nil? true
      public? true
    end

    # Hogar (ETAPA_9.md §9c) — editado vía `join_household`/`leave_household`,
    # no por `update` directo.
    belongs_to :household, SgAdmin.Accounts.Household do
      allow_nil? true
      public? true
    end

    has_many :memberships, SgAdmin.Groups.Membership do
      destination_attribute :profile_id
    end

    has_many :attendances, SgAdmin.Groups.Attendance do
      destination_attribute :profile_id
    end

    # Seguimiento por ciclos (ETAPA_10.md): todos los casos de la persona y
    # el abierto más reciente (varias rutas a la vez → el más nuevo).
    has_many :follow_up_cases, SgAdmin.FollowUp.FollowUpCase do
      destination_attribute :profile_id
    end

    has_one :open_follow_up_case, SgAdmin.FollowUp.FollowUpCase do
      destination_attribute :profile_id
      filter expr(status != :closed)
      sort opened_at: :desc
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
