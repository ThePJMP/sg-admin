defmodule SgAdmin.FollowUp.CaseReport do
  @moduledoc """
  El reporte periódico de un caso (`ETAPA_10.md` §12, 10d): lo que el
  responsable entrega cada semana a la coordinación de la ruta. Una fila por
  `(caso, periodo)`; entregar de nuevo en el mismo periodo la corrige.

  El periodo es la semana ISO en la que se entrega (`period_start` = el
  lunes). `snapshot` congela el resumen de criterios al momento de entregar
  (`CaseCriteria.snapshot/1`): el reporte no cambia aunque después cambie la
  asistencia. Qué casos deben reporte este periodo lo decide
  `SgAdmin.FollowUp.CaseReports`, no este recurso.

  Solo se puede entregar sobre un caso abierto de una ruta que pida reportes
  (`FollowUpTrack.report_weekday`).
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.FollowUp,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "case_reports"
    repo SgAdmin.Repo

    references do
      reference :follow_up_case, on_delete: :delete
      reference :submitted_by, on_delete: :nilify
    end
  end

  actions do
    defaults [:read]

    create :submit do
      description "Entrega (o corrige) el reporte del periodo en curso."
      accept [:follow_up_case_id, :comment]
      upsert? true
      upsert_identity :unique_case_period
      upsert_fields [:comment, :snapshot, :submitted_by_id, :submitted_at]
      validate SgAdmin.FollowUp.Validations.CaseAcceptsReport
      change SgAdmin.FollowUp.Changes.StampCaseReport
      change {SgAdmin.FollowUp.Changes.StampCaseActor, field: :submitted_by_id}
    end
  end

  policies do
    bypass SgAdmin.Accounts.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if {SgAdmin.FollowUp.Checks.ActorCanSeeCase, via: :follow_up_case}
    end

    policy action_type(:create) do
      authorize_if SgAdmin.FollowUp.Checks.ActorCanWorkCase
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :period_start, :date, allow_nil?: false, public?: true

    attribute :comment, :string do
      public? true
      constraints max_length: 1000
    end

    attribute :snapshot, :map, public?: true
    attribute :submitted_at, :utc_datetime_usec, allow_nil?: false, public?: true

    timestamps()
  end

  relationships do
    belongs_to :follow_up_case, SgAdmin.FollowUp.FollowUpCase, allow_nil?: false, public?: true
    belongs_to :submitted_by, SgAdmin.Accounts.Profile, public?: true
  end

  identities do
    identity :unique_case_period, [:follow_up_case_id, :period_start]
  end
end
