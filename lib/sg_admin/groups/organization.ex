defmodule SgAdmin.Groups.Organization do
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshPaperTrail.Resource]

  postgres do
    table "organizations"
    repo SgAdmin.Repo

    migration_defaults attendance_alert_settings: "nil", default_country_code: "\"+52\""
  end

  # Audit trail for org config — chiefly who tuned the attendance-alert
  # thresholds (`update_attendance_alert_settings`) and when.
  paper_trail do
    change_tracking_mode :changes_only
    store_action_name? true
    ignore_attributes [:inserted_at, :updated_at]
    # organizations can be genuinely deleted; keep their history rather than
    # blocking the delete on a FK from the version rows.
    reference_source? false
    # Who tuned the config — feeds the "Quién" column of the audit log
    # (design_handoff_admin §8, PLAN.md Etapa 9).
    belongs_to_actor :user, SgAdmin.Accounts.User, domain: SgAdmin.Accounts
  end

  actions do
    defaults [:read, :destroy, update: [:name, :default_country_code]]

    create :create do
      accept [:name]
      # Seed the standard absence reasons (PLAN.md Etapa 8).
      change SgAdmin.Groups.Changes.SeedAbsenceReasons
    end

    update :update_attendance_alert_settings do
      accept [:attendance_alert_settings]
    end
  end

  policies do
    bypass SgAdmin.Accounts.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action(:update_attendance_alert_settings) do
      authorize_if SgAdmin.Accounts.Checks.ActorIsAdmin
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action_type([:update, :destroy]) do
      authorize_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string do
      allow_nil? false
      public? true
    end

    # Prefijo para normalizar teléfonos que llegan sin código de país
    # (`Changes.NormalizePhone`, ETAPA_9.md §3/9b) — imprescindible para que
    # los enlaces `wa.me` funcionen.
    attribute :default_country_code, :string do
      allow_nil? false
      default "+52"
      public? true
    end

    # Per-org config for the person-attendance alert engine. See
    # `SgAdmin.Groups.AttendanceAlertSettings`.
    attribute :attendance_alert_settings, SgAdmin.Groups.AttendanceAlertSettings do
      default %{}
      public? true
    end

    timestamps()
  end

  relationships do
    has_many :groups, SgAdmin.Groups.Group
  end
end
