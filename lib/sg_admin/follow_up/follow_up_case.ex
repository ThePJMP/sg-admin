defmodule SgAdmin.FollowUp.FollowUpCase do
  @moduledoc """
  Una persona en una ruta de seguimiento, durante un ciclo
  (`design_handoff_asistencia/ETAPA_10.md` §3.1/§4). Reemplaza al par
  suelto `consolidation_stage_id` (ya eliminado de `Profile`) + `follow_up_owner_id` de la
  Etapa 9a: aquí "cerrado" es un estado real (con motivo, quién y cuándo) y
  una persona puede tener varios ciclos a lo largo del tiempo.

  Máquina de estados:

      open ──propose_closure──► closure_requested ──approve_closure──► closed
       ▲  ▲                          │                                   │
       │  └─────return_to_owner──────┘                                   │
       │                                                                 │
       └──────────────────────────── reopen ─────────────────────────────┘
      (close_by_exception cierra desde open o closure_requested)

  El responsable (`owner`) vive aquí y es reasignable; el atributo
  `Profile.follow_up_owner_id` se sincroniza con el del caso abierto
  (`Changes.SyncProfileOwner`) para que Personas/Home sigan leyéndolo, y
  `FollowUp.assign_profile_owner/3` se niega a escribirlo mientras haya un
  caso abierto (`Accounts.Validations.NoOpenFollowUpCase`).

  Una sola fila abierta por `(profile, track)`. `closure_snapshot` guarda
  lo que se exigía al cerrar (criterios llegan en 10c; por ahora solo la
  marca de excepción).
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.FollowUp,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshPaperTrail.Resource]

  postgres do
    table "follow_up_cases"
    repo SgAdmin.Repo

    identity_wheres_to_sql one_open_case_per_profile_track: "status != 'closed'"

    references do
      reference :profile, on_delete: :delete
      reference :track, on_delete: :restrict
      reference :stage, on_delete: :restrict
      reference :owner, on_delete: :nilify
      reference :opened_by, on_delete: :nilify
      reference :suggested_owner, on_delete: :nilify
      reference :source, on_delete: :nilify
      reference :closure_requested_by, on_delete: :nilify
      reference :closed_by, on_delete: :nilify
      reference :closure_reason, on_delete: :restrict
      reference :source_event, on_delete: :nilify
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
    defaults [:read, :destroy]

    read :open do
      description "Cases not closed yet (open or waiting for the coordinator's approval)."
      filter expr(status != :closed)
    end

    read :for_profile do
      argument :profile_id, :uuid, allow_nil?: false
      filter expr(profile_id == ^arg(:profile_id))
      prepare build(sort: [opened_at: :desc])
    end

    create :open_case do
      description "Abre un ciclo para una persona en una ruta; arranca en la primera etapa activa de la ruta."

      accept [
        :profile_id,
        :track_id,
        :owner_id,
        :suggested_owner_id,
        :source_id,
        :source_event_id,
        :source_note,
        :opened_at
      ]

      validate SgAdmin.FollowUp.Validations.OwnerAssignable
      validate SgAdmin.FollowUp.Validations.SourceInTrack
      change SgAdmin.FollowUp.Changes.SetCaseOpeningDefaults
      change SgAdmin.FollowUp.Changes.LogCaseOpened
    end

    update :assign_owner do
      description "Asigna, reasigna o quita el responsable del caso. Autogenera Activity{kind: :handoff}."
      accept [:owner_id]
      require_atomic? false
      validate attribute_does_not_equal(:status, :closed), message: "el caso ya está cerrado"
      validate SgAdmin.FollowUp.Validations.OwnerAssignable
      change SgAdmin.FollowUp.Changes.LogCaseOwnerChange
    end

    update :set_stage do
      description "Mueve el caso a otra etapa de su ruta. Autogenera Activity{kind: :stage_change}."
      accept [:stage_id]
      require_atomic? false
      validate attribute_does_not_equal(:status, :closed), message: "el caso ya está cerrado"
      validate SgAdmin.FollowUp.Validations.StageInTrack
      validate SgAdmin.FollowUp.Validations.NoExitToExit
      change SgAdmin.FollowUp.Changes.LogCaseStageChange
    end

    destroy :undo_capture do
      description "El capturista deshace su propia captura poco después, mientras siga abierta y sin responsable (ETAPA_10.md §6a). No borra el perfil."
      require_atomic? false
      validate SgAdmin.FollowUp.Validations.CaseUntouched
      change SgAdmin.FollowUp.Changes.CancelStageTasks
    end

    update :reassign_to do
      description "Interna: la fusión de duplicados (`Accounts.Changes.MergeProfileInto`) mueve el caso al perfil que se queda."
      accept [:profile_id]
    end

    update :reassign_owner_to do
      description "Interna: la fusión de duplicados cambia al responsable absorbido por el que se queda."
      accept [:owner_id]
    end

    update :propose_closure do
      description "El responsable (o quien gestiona a la persona) pide el cierre; el coordinador decide."
      accept []
      require_atomic? false

      validate attribute_equals(:status, :open),
        message: "solo un caso abierto puede proponer cierre"

      validate SgAdmin.FollowUp.Validations.RequiredCriteriaMet

      change set_attribute(:status, :closure_requested)
      change set_attribute(:closure_requested_at, &DateTime.utc_now/0)
      change {SgAdmin.FollowUp.Changes.StampCaseActor, field: :closure_requested_by_id}
      change {SgAdmin.FollowUp.Changes.LogCaseUpdate, message: "Cierre propuesto"}
    end

    update :return_to_owner do
      description "El coordinador devuelve la propuesta de cierre con una nota obligatoria."
      accept []
      require_atomic? false
      argument :note, :string, allow_nil?: false

      validate attribute_equals(:status, :closure_requested),
        message: "el caso no está esperando aprobación"

      change set_attribute(:status, :open)
      change set_attribute(:closure_requested_at, nil)
      change set_attribute(:closure_requested_by_id, nil)

      change {SgAdmin.FollowUp.Changes.LogCaseUpdate,
              message: "Cierre devuelto", note_argument: :note}
    end

    update :approve_closure do
      description "El coordinador aprueba la propuesta de cierre, con motivo del catálogo de la ruta."
      accept [:closure_reason_id, :closure_note]
      require_atomic? false

      validate attribute_equals(:status, :closure_requested),
        message: "el caso no está esperando aprobación"

      validate present(:closure_reason_id), message: "elige un motivo de cierre"
      validate SgAdmin.FollowUp.Validations.ReasonInTrack
      validate SgAdmin.FollowUp.Validations.SuccessNeedsContactOrNote
      change {SgAdmin.FollowUp.Changes.StampCaseClosure, exception?: false}
    end

    update :close_by_exception do
      description "El coordinador cierra sin esperar propuesta ni criterios; motivo y nota obligatorios."
      accept [:closure_reason_id, :closure_note]
      require_atomic? false

      validate attribute_in(:status, [:open, :closure_requested]),
        message: "el caso ya está cerrado"

      validate present(:closure_reason_id), message: "elige un motivo de cierre"
      validate present(:closure_note), message: "explica por qué se cierra por excepción"
      validate SgAdmin.FollowUp.Validations.ReasonInTrack
      change {SgAdmin.FollowUp.Changes.StampCaseClosure, exception?: true}
    end

    update :reopen do
      description "El coordinador reabre un caso cerrado; falla si la persona ya tiene otro abierto en la ruta."
      accept []
      require_atomic? false
      validate attribute_equals(:status, :closed), message: "el caso no está cerrado"
      change set_attribute(:status, :open)
      change set_attribute(:closed_at, nil)
      change set_attribute(:closed_by_id, nil)
      change set_attribute(:closure_reason_id, nil)
      change set_attribute(:closure_note, nil)
      change set_attribute(:closure_snapshot, nil)
      change set_attribute(:closure_requested_at, nil)
      change set_attribute(:closure_requested_by_id, nil)
      change SgAdmin.FollowUp.Changes.ReturnToWorkingStage
      change {SgAdmin.FollowUp.Changes.LogCaseUpdate, message: "Caso reabierto"}
    end
  end

  policies do
    bypass SgAdmin.Accounts.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if SgAdmin.FollowUp.Checks.ActorCanSeeCase
    end

    policy action(:open_case) do
      authorize_if {SgAdmin.FollowUp.Checks.ActorOnTrackTeam, roles: [:coordinator, :capture]}
      authorize_if SgAdmin.Groups.Checks.ActorManagesProfileGroups
    end

    policy action(:undo_capture) do
      authorize_if SgAdmin.Groups.Checks.ActorCapturedRecently
    end

    policy action([:assign_owner, :set_stage, :propose_closure]) do
      authorize_if {SgAdmin.FollowUp.Checks.ActorOnTrackTeam, roles: [:coordinator]}
      authorize_if SgAdmin.Groups.Checks.ActorManagesProfileGroups
      authorize_if relates_to_actor_via([:owner, :user])
    end

    policy action([:return_to_owner, :approve_closure, :close_by_exception, :reopen]) do
      authorize_if {SgAdmin.FollowUp.Checks.ActorOnTrackTeam, roles: [:coordinator]}
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :status, :atom do
      constraints one_of: [:open, :closure_requested, :closed]
      allow_nil? false
      default :open
      public? true
    end

    attribute :opened_at, :utc_datetime_usec do
      allow_nil? false
      public? true
    end

    attribute :source_note, :string do
      public? true
      constraints max_length: 500
    end

    attribute :closure_requested_at, :utc_datetime_usec, public?: true
    attribute :closed_at, :utc_datetime_usec, public?: true

    attribute :closure_note, :string do
      public? true
      constraints max_length: 2000
    end

    attribute :closure_snapshot, :map, public?: true

    timestamps()
  end

  relationships do
    belongs_to :profile, SgAdmin.Accounts.Profile do
      allow_nil? false
      public? true
    end

    belongs_to :track, SgAdmin.FollowUp.FollowUpTrack do
      allow_nil? false
      public? true
    end

    belongs_to :stage, SgAdmin.FollowUp.ConsolidationStage do
      allow_nil? false
      public? true
    end

    belongs_to :owner, SgAdmin.Accounts.Profile, public?: true
    belongs_to :opened_by, SgAdmin.Accounts.Profile, public?: true

    # Solo informativo: a quién cree el capturista que le toca. La
    # asignación real es de la coordinación (`assign_owner`).
    belongs_to :suggested_owner, SgAdmin.Accounts.Profile, public?: true
    belongs_to :source, SgAdmin.FollowUp.CaseSource, public?: true
    belongs_to :source_event, SgAdmin.Groups.Event, public?: true
    belongs_to :closure_requested_by, SgAdmin.Accounts.Profile, public?: true
    belongs_to :closed_by, SgAdmin.Accounts.Profile, public?: true
    belongs_to :closure_reason, SgAdmin.FollowUp.ClosureReason, public?: true

    has_many :checks, SgAdmin.FollowUp.CaseCheck, destination_attribute: :follow_up_case_id
  end

  identities do
    identity :one_open_case_per_profile_track, [:profile_id, :track_id],
      where: expr(status != :closed),
      message: "la persona ya tiene un caso abierto en esta ruta"
  end
end
