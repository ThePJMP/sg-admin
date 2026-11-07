defmodule SgAdmin.FollowUp.Activity do
  @moduledoc """
  A lightweight CRM entry (`design_handoff_asistencia/ETAPA_8.md`): a note,
  a logged contact (call/visit/message), or an assignable task, attached to
  a person **or** a group **or** an event — or none of those, a personal
  activity of the actor's own. Not true polymorphism: three nullable FKs,
  at most one set (`Validations.SingleTarget`).

  Consolidates two Etapa 6/7 resources that turned out too thin:
  `AttendanceContact` (one click, no note UI, admin-only undo, invisible
  once the alert window passed) and `ProfileNote` (a near-duplicate
  free-text timeline entry). Both are migrated into `activities` rows —
  `note`/`call` — see the `20260914*_add_activity_resource.exs` migration.

  `note`/`call`/`visit`/`message` normally arrive already `:done` — they
  record something that already happened. `:task` arrives `:pending`, with
  an optional `due_on` and `assigned_to` — `assigned_to_id` must be the
  actor's own profile or someone they manage
  (`Validations.AssignedToInScope`). Completing a recurring task
  (`recurrence != :none`, 8b) regenerates the next occurrence instead of
  scheduling anything — see `Changes.GenerateNextRecurrence`.

  `AttendanceAlertsLive.recent_activities/2` reads `:call`/`:visit`/
  `:message` activities on a profile within the alert window to suppress an
  alert the same way `AttendanceContact` used to — that suppression lives
  in the LiveView layer, not here.

  `occurred_on` is the day it happened (default today); `inserted_at` is only
  when it was registered. `outcome` says whether a call/visit reached the person
  (`:not_reached` does not count as a contact).

  `created_by_id` (who *registered* the activity) is distinct from
  `participants` (who was actually there — a leader visiting with their
  sub-leader, say). `log`/`add_task` take an optional `participant_ids`
  argument (`Changes.AttachActivityParticipants`, default: just the actor)
  edited later via `add_participant`/`remove_participant`
  (Etapa 9c, participantes múltiples (commit fee688b)).
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.FollowUp,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "activities"
    repo SgAdmin.Repo

    references do
      reference :profile, on_delete: :delete
      reference :group, on_delete: :delete
      reference :event, on_delete: :delete
      reference :follow_up_case, on_delete: :nilify
      reference :stage_task_template, on_delete: :nilify
      reference :created_by, on_delete: :nilify
      reference :assigned_to, on_delete: :nilify
    end
  end

  actions do
    defaults [:read, :destroy]

    create :log do
      description "note/call/visit/message — a record of something that already happened."

      accept [
        :kind,
        :body,
        :occurred_on,
        :outcome,
        :profile_id,
        :group_id,
        :event_id,
        :follow_up_case_id
      ]

      argument :participant_ids, {:array, :uuid}
      validate one_of(:kind, [:note, :call, :visit, :message])
      validate SgAdmin.FollowUp.Validations.NotInFuture
      validate SgAdmin.FollowUp.Validations.CaseMatchesProfile
      validate {SgAdmin.FollowUp.Validations.ParticipantsInScope, argument: :participant_ids}
      change SgAdmin.FollowUp.Changes.StampActivityAuthor
      change SgAdmin.FollowUp.Changes.AttachActivityParticipants
    end

    create :add_task do
      accept [
        :body,
        :due_on,
        :recurrence,
        :profile_id,
        :group_id,
        :event_id,
        :assigned_to_id,
        :follow_up_case_id
      ]

      argument :participant_ids, {:array, :uuid}
      change set_attribute(:kind, :task)
      change set_attribute(:status, :pending)
      change SgAdmin.FollowUp.Changes.StampActivityAuthor
      change SgAdmin.FollowUp.Changes.AttachActivityParticipants
      validate SgAdmin.FollowUp.Validations.AssignedToInScope
      validate {SgAdmin.FollowUp.Validations.ParticipantsInScope, argument: :participant_ids}
    end

    create :add_template_task do
      description "Tarea autogenerada por una plantilla de etapa (`SgAdmin.FollowUp.StageTasks`, ETAPA_10.md §8): se crea al entrar el caso a la etapa, ya asignada. Solo se invoca desde código; la asignación no pasa por `AssignedToInScope` porque la decide la configuración de la ruta, no quien movió el caso."

      accept [
        :body,
        :due_on,
        :profile_id,
        :assigned_to_id,
        :follow_up_case_id,
        :stage_task_template_id
      ]

      change set_attribute(:kind, :task)
      change set_attribute(:status, :pending)
      change SgAdmin.FollowUp.Changes.StampActivityAuthor
    end

    create :log_handoff do
      description "Autogenerada por FollowUp.assign_profile_owner / FollowUpCase.assign_owner (ETAPA_9.md §2, ETAPA_10.md §4) — kind forzado por código, nunca desde un formulario/parámetro de usuario."
      accept [:body, :profile_id, :follow_up_case_id]
      change set_attribute(:kind, :handoff)
      change SgAdmin.FollowUp.Changes.StampActivityAuthor
    end

    create :log_stage_change do
      description "Autogenerada por FollowUpCase.set_stage (ETAPA_10.md §4) — kind forzado por código, nunca desde un formulario/parámetro de usuario."
      accept [:body, :profile_id, :follow_up_case_id]
      change set_attribute(:kind, :stage_change)
      change SgAdmin.FollowUp.Changes.StampActivityAuthor
    end

    create :log_case_event do
      description "Autogenerada por las transiciones de FollowUpCase (ETAPA_10.md §4): abierto, cerrado u otro cambio de estado. Solo se invoca desde código."
      accept [:kind, :body, :profile_id, :follow_up_case_id]
      validate one_of(:kind, [:case_opened, :case_closed, :case_update])
      change SgAdmin.FollowUp.Changes.StampActivityAuthor
    end

    read :involving do
      description "Activities a profile took part in: registered them, was assigned them, or was one of the participants — so a sub-leader sees the visit a leader logged with them (Etapa 9c, participantes múltiples)."
      argument :profile_id, :uuid, allow_nil?: false

      filter expr(
               created_by_id == ^arg(:profile_id) or assigned_to_id == ^arg(:profile_id) or
                 exists(activity_participants, profile_id == ^arg(:profile_id))
             )
    end

    update :set_outcome do
      description "«No contestó» / «No estaba» after the fact: a contact attempt that did not reach the person."
      accept [:outcome]
      require_atomic? false
    end

    update :complete do
      accept []
      require_atomic? false
      change set_attribute(:status, :done)
      change set_attribute(:completed_at, &DateTime.utc_now/0)
      change SgAdmin.Groups.Changes.GenerateNextRecurrence
    end

    update :postpone do
      description "Bumps a pending task's due_on a week out (Hoy \"Pendientes\")."
      accept []
      require_atomic? false
      change SgAdmin.FollowUp.Changes.PostponeActivity
    end

    update :reopen do
      accept []
      require_atomic? false
      change set_attribute(:status, :pending)
      change set_attribute(:completed_at, nil)
    end

    update :cancel do
      accept []
      require_atomic? false
      change set_attribute(:status, :cancelled)
    end

    update :add_participant do
      description "\"Se me olvidó agregar a Luis\" — adds one profile to an already-logged activity."
      accept []
      require_atomic? false
      argument :profile_id, :uuid, allow_nil?: false
      validate {SgAdmin.FollowUp.Validations.ParticipantsInScope, argument: :profile_id}
      change SgAdmin.FollowUp.Changes.AddActivityParticipant
    end

    update :remove_participant do
      accept []
      require_atomic? false
      argument :profile_id, :uuid, allow_nil?: false
      change SgAdmin.FollowUp.Changes.RemoveActivityParticipant
    end

    update :reassign_to do
      description "Moves this activity to another Profile during a duplicate merge (`SgAdmin.Accounts.Profile.merge_into`)."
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
      authorize_if SgAdmin.FollowUp.Checks.ActorCanReadActivity
    end

    policy action_type(:create) do
      authorize_if SgAdmin.FollowUp.Checks.ActorManagesActivityTarget
    end

    policy action_type(:update) do
      authorize_if SgAdmin.FollowUp.Checks.ActorManagesActivityTarget
    end

    # destroy: the author, or admin (bypass above). Nothing else.
    policy action_type(:destroy) do
      authorize_if SgAdmin.FollowUp.Checks.ActorCreatedActivity
    end
  end

  validations do
    validate SgAdmin.Groups.Validations.SingleTarget
  end

  attributes do
    uuid_primary_key :id

    attribute :kind, :atom do
      constraints one_of: [
                    :note,
                    :call,
                    :visit,
                    :message,
                    :task,
                    :handoff,
                    :stage_change,
                    :case_opened,
                    :case_closed,
                    :case_update
                  ]

      allow_nil? false
      public? true
    end

    # Did the call or visit reach the person? A `:not_reached` attempt stays on
    # the timeline but does not count as a contact: it neither silences an
    # alert nor counts toward a case's closure criteria.
    attribute :outcome, :atom do
      constraints one_of: [:reached, :not_reached]
      default :reached
      allow_nil? false
      public? true
    end

    attribute :body, :string do
      public? true
      constraints max_length: 2000
    end

    attribute :due_on, :date, public?: true

    # The local day it happened. Defaults to today; `:log` accepts an earlier
    # day for a call or visit registered afterwards. Everything that shows or
    # filters "when" reads this, not `inserted_at` (when it was typed in).
    attribute :occurred_on, :date do
      allow_nil? false
      default &SgAdmin.LocalDate.today/0
      public? true
    end

    attribute :status, :atom do
      constraints one_of: [:pending, :done, :cancelled]
      default :done
      allow_nil? false
      public? true
    end

    attribute :completed_at, :utc_datetime_usec, public?: true

    # Task-only (8b): re-created by `Changes.GenerateNextRecurrence` when a
    # recurring task is completed, `due_on` shifted by the interval — no
    # scheduler, next occurrence only exists once the current one is done.
    attribute :recurrence, :atom do
      constraints one_of: [:none, :weekly, :biweekly, :monthly]
      default :none
      allow_nil? false
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :profile, SgAdmin.Accounts.Profile do
      allow_nil? true
      public? true
    end

    belongs_to :group, SgAdmin.Groups.Group do
      allow_nil? true
      public? true
    end

    belongs_to :event, SgAdmin.Groups.Event do
      allow_nil? true
      public? true
    end

    # Anotación, no objetivo: `SingleTarget` no la cuenta (ETAPA_10.md §3.2).
    belongs_to :follow_up_case, SgAdmin.FollowUp.FollowUpCase do
      allow_nil? true
      public? true
    end

    # La plantilla de etapa que generó esta tarea (nulo si se creó a mano).
    belongs_to :stage_task_template, SgAdmin.FollowUp.StageTaskTemplate do
      allow_nil? true
      public? true
    end

    belongs_to :created_by, SgAdmin.Accounts.Profile do
      allow_nil? true
      public? true
    end

    belongs_to :assigned_to, SgAdmin.Accounts.Profile do
      allow_nil? true
      public? true
    end

    has_many :activity_participants, SgAdmin.FollowUp.ActivityParticipant do
      source_attribute :id
      destination_attribute :activity_id
    end

    many_to_many :participants, SgAdmin.Accounts.Profile do
      source_attribute_on_join_resource :activity_id
      destination_attribute_on_join_resource :profile_id
      join_relationship :activity_participants
      public? true
    end
  end
end
