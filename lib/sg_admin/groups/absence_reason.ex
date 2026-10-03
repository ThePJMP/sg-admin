defmodule SgAdmin.Groups.AbsenceReason do
  @moduledoc """
  El motivo que elige el líder al marcar una falta — `design_handoff_admin`
  §3, PLAN.md Etapa 8. Reemplaza el enum `Attendance.absence_reason`
  (`:illness`, `:travel`, …) por un recurso configurable por `Organization`.

  `breaks_streak?` decide si una ausencia con este motivo **corta** la racha
  de ausencias seguidas (como una asistencia) o **suma** a ella (como una
  falta sin avisar). Lo lee `SgAdmin.Groups.AttendanceAlerts` por fila, no
  por `status`: una falta con motivo `breaks_streak?: false` deja
  `status: :justified` pero sigue contando para la alerta.

  Archivar un motivo lo saca del bottom sheet de captura; las asistencias
  históricas que lo usan lo siguen mostrando.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshArchival.Resource, AshPaperTrail.Resource]

  postgres do
    table "absence_reasons"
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
      create: [:name, :breaks_streak?, :organization_id],
      update: [:name, :breaks_streak?]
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

    attribute :breaks_streak?, :boolean do
      allow_nil? false
      default true
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :organization, SgAdmin.Groups.Organization do
      allow_nil? false
    end

    has_many :attendances, SgAdmin.Groups.Attendance do
      destination_attribute :absence_reason_id
    end
  end

  aggregates do
    # "Usos este mes" en la tabla /admin/absence-reasons (design_handoff_admin §3):
    # asistencias marcadas con este motivo dentro del mes en curso.
    count :uses_this_month, :attendances do
      filter expr(
               fragment("date_trunc('month', ?)", marked_at) ==
                 fragment("date_trunc('month', now())")
             )
    end
  end

  identities do
    identity :unique_name_per_organization, [:organization_id, :name],
      where: expr(is_nil(archived_at))
  end
end
