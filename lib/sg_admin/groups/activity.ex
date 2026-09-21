defmodule SgAdmin.Groups.Activity do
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
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "activities"
    repo SgAdmin.Repo

    references do
      reference :profile, on_delete: :delete
      reference :group, on_delete: :delete
      reference :event, on_delete: :delete
      reference :created_by, on_delete: :nilify
      reference :assigned_to, on_delete: :nilify
    end
  end

  actions do
    defaults [:read, :destroy]

    create :log do
      description "note/call/visit/message — a record of something that already happened."
      accept [:kind, :body, :profile_id, :group_id, :event_id]
      validate one_of(:kind, [:note, :call, :visit, :message])
      change SgAdmin.Groups.Changes.StampActivityAuthor
    end

    create :add_task do
      accept [
        :body,
        :due_on,
        :recurrence,
        :profile_id,
        :group_id,
        :event_id,
        :assigned_to_id
      ]

      change set_attribute(:kind, :task)
      change set_attribute(:status, :pending)
      change SgAdmin.Groups.Changes.StampActivityAuthor
      validate SgAdmin.Groups.Validations.AssignedToInScope
    end

    create :log_handoff do
      description "Autogenerada por Profile.assign_follow_up_owner (ETAPA_9.md §2) — kind forzado por código, nunca desde un formulario/parámetro de usuario."
      accept [:body, :profile_id]
      change set_attribute(:kind, :handoff)
      change SgAdmin.Groups.Changes.StampActivityAuthor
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
      change SgAdmin.Groups.Changes.PostponeActivity
    end

    update :reopen do
      accept []
      require_atomic? false
      change set_attribute(:status, :pending)
      change set_attribute(:completed_at, nil)
    end

    update :cancel do
      accept []
      change set_attribute(:status, :cancelled)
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
    bypass SgAdmin.Groups.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action_type(:create) do
      authorize_if SgAdmin.Groups.Checks.ActorManagesActivityTarget
    end

    policy action_type(:update) do
      authorize_if SgAdmin.Groups.Checks.ActorManagesActivityTarget
    end

    # destroy: the author, or admin (bypass above). Nothing else.
    policy action_type(:destroy) do
      authorize_if SgAdmin.Groups.Checks.ActorCreatedActivity
    end
  end

  validations do
    validate SgAdmin.Groups.Validations.SingleTarget
  end

  attributes do
    uuid_primary_key :id

    attribute :kind, :atom do
      constraints one_of: [:note, :call, :visit, :message, :task, :handoff]
      allow_nil? false
      public? true
    end

    attribute :body, :string do
      public? true
      constraints max_length: 2000
    end

    attribute :due_on, :date, public?: true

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

    belongs_to :created_by, SgAdmin.Accounts.Profile do
      allow_nil? true
      public? true
    end

    belongs_to :assigned_to, SgAdmin.Accounts.Profile do
      allow_nil? true
      public? true
    end
  end
end
