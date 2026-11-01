defmodule SgAdmin.FollowUp.FollowUpTrack do
  @moduledoc """
  Una ruta de seguimiento ("Nuevo creyente", "Visita"…) configurable por
  `Organization` (`design_handoff_asistencia/ETAPA_10.md` §3.1). Cada ruta
  tiene sus propias etapas (`ConsolidationStage`), motivos de cierre
  (`ClosureReason`) y equipo (`TrackTeamMember`). Nada del código ramifica
  por el nombre de una ruta.

  `public_signup_default?` marca la ruta en la que entra el alta pública
  (`Profile.create_public_signup`); a lo más una por organización — la acción
  `set_public_signup_default` apaga las demás. Sin ninguna marcada, el alta
  usa la primera ruta activa.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.FollowUp,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshArchival.Resource, AshPaperTrail.Resource]

  postgres do
    table "follow_up_tracks"
    repo SgAdmin.Repo

    identity_wheres_to_sql unique_name_per_organization: "archived_at IS NULL"
  end

  archive do
    exclude_read_actions [:all_including_archived, :archived]
    exclude_destroy_actions [:delete_permanently]
  end

  paper_trail do
    change_tracking_mode :changes_only
    store_action_name? true
    ignore_attributes [:inserted_at, :updated_at]
    reference_source? false
    belongs_to_actor :user, SgAdmin.Accounts.User, domain: SgAdmin.Accounts
  end

  actions do
    defaults [:read, :destroy, update: [:name, :position, :report_weekday, :aging_days]]

    read :ordered do
      description "Active tracks in display order."
      prepare build(sort: [position: :asc, inserted_at: :asc])
    end

    create :create do
      description "Agrega la ruta al final (position = última + 1)."
      accept [:name, :organization_id]
      change SgAdmin.FollowUp.Changes.AppendTrackPosition
    end

    update :set_public_signup_default do
      description "Hace de esta ruta el destino del alta pública y lo quita de las demás de la organización."
      accept []
      require_atomic? false
      change set_attribute(:public_signup_default?, true)
      change SgAdmin.FollowUp.Changes.ClearOtherPublicSignupDefaults
    end

    update :set_absence_followup do
      description "Hace de esta ruta la que recibe los casos abiertos desde Alertas y lo quita de las demás de la organización."
      accept []
      require_atomic? false
      change set_attribute(:absence_followup?, true)
      change SgAdmin.FollowUp.Changes.ClearOtherAbsenceFollowups
    end

    update :clear_absence_followup do
      accept []
      change set_attribute(:absence_followup?, false)
    end

    update :clear_public_signup_default do
      accept []
      change set_attribute(:public_signup_default?, false)
    end

    read :all_including_archived do
      prepare build(sort: [position: :asc, inserted_at: :asc])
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

    attribute :position, :integer do
      allow_nil? false
      default 0
      public? true
    end

    attribute :report_weekday, :integer do
      description "Día de la semana (1 = lunes … 7 = domingo) en que vence el reporte de los casos; nulo = la ruta no pide reportes."
      public? true
      constraints min: 1, max: 7
    end

    attribute :aging_days, :integer do
      description "Días sin contacto con la persona tras los cuales un caso se considera envejecido; nulo = la ruta no lo vigila."
      public? true
      constraints min: 1
    end

    attribute :public_signup_default?, :boolean do
      allow_nil? false
      default false
      public? true
    end

    attribute :absence_followup?, :boolean do
      description "La ruta en que «Abrir seguimiento» (Alertas) abre el caso de una persona que dejó de asistir; a lo más una por organización."
      allow_nil? false
      default false
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :organization, SgAdmin.Groups.Organization do
      allow_nil? false
    end

    has_many :stages, SgAdmin.FollowUp.ConsolidationStage, destination_attribute: :track_id
    has_many :closure_reasons, SgAdmin.FollowUp.ClosureReason, destination_attribute: :track_id
    has_many :team, SgAdmin.FollowUp.TrackTeamMember, destination_attribute: :track_id
    has_many :criteria, SgAdmin.FollowUp.ClosureCriterion, destination_attribute: :track_id
    has_many :sources, SgAdmin.FollowUp.CaseSource, destination_attribute: :track_id
    has_many :cases, SgAdmin.FollowUp.FollowUpCase, destination_attribute: :track_id
  end

  aggregates do
    count :open_cases_count, :cases do
      filter expr(status != :closed)
    end
  end

  identities do
    identity :unique_name_per_organization, [:organization_id, :name],
      where: expr(is_nil(archived_at))
  end
end
