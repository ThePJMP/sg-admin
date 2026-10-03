defmodule SgAdmin.FollowUp.CaseCheck do
  @moduledoc """
  La marca de un líder sobre un criterio manual de un caso
  (`ETAPA_10.md` §3.3): quién, cuándo y con qué nota. Para `:manual_check`
  basta que exista la fila; para `:manual_count`, `value` es el progreso
  (lecciones completadas…). Una fila por `(caso, criterio)`: marcar de nuevo
  la reemplaza (upsert), desmarcar la borra. Los criterios automáticos no
  se guardan aquí: se evalúan al leer (`SgAdmin.FollowUp.CaseCriteria`).
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.FollowUp,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshPaperTrail.Resource]

  postgres do
    table "case_checks"
    repo SgAdmin.Repo

    references do
      reference :follow_up_case, on_delete: :delete
      reference :criterion, on_delete: :delete
      reference :checked_by, on_delete: :nilify
    end
  end

  paper_trail do
    change_tracking_mode :changes_only
    store_action_name? true
    ignore_attributes [:inserted_at, :updated_at]
    reference_source? false
    belongs_to_actor :user, SgAdmin.Accounts.User, domain: SgAdmin.Accounts
  end

  actions do
    defaults [:read]

    create :mark do
      description "Marca (o actualiza) un criterio manual del caso."
      accept [:follow_up_case_id, :criterion_id, :value, :note]
      upsert? true
      upsert_identity :unique_case_criterion
      upsert_fields [:value, :note, :checked_by_id, :checked_at]
      validate SgAdmin.FollowUp.Validations.CheckableCriterion
      change {SgAdmin.FollowUp.Changes.StampCaseActor, field: :checked_by_id}
      change set_attribute(:checked_at, &DateTime.utc_now/0)
    end

    destroy :clear do
      description "Desmarca el criterio manual."
      require_atomic? false
      validate SgAdmin.FollowUp.Validations.CaseNotClosed
    end
  end

  policies do
    bypass SgAdmin.Accounts.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if {SgAdmin.FollowUp.Checks.ActorCanSeeCase, via: :follow_up_case}
    end

    policy action_type([:create, :destroy]) do
      authorize_if SgAdmin.FollowUp.Checks.ActorCanWorkCase
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :value, :integer do
      public? true
      constraints min: 0
    end

    attribute :note, :string do
      public? true
      constraints max_length: 500
    end

    attribute :checked_at, :utc_datetime_usec, allow_nil?: false, public?: true

    timestamps()
  end

  relationships do
    belongs_to :follow_up_case, SgAdmin.FollowUp.FollowUpCase, allow_nil?: false, public?: true
    belongs_to :criterion, SgAdmin.FollowUp.ClosureCriterion, allow_nil?: false, public?: true
    belongs_to :checked_by, SgAdmin.Accounts.Profile, public?: true
  end

  identities do
    identity :unique_case_criterion, [:follow_up_case_id, :criterion_id]
  end
end
