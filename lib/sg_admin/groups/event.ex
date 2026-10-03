defmodule SgAdmin.Groups.Event do
  @moduledoc """
  Declares an event for one organizing `Group`, or directly for an
  `Organization` (exactly one of `group_id` / `organization_id`, see
  `SgAdmin.Groups.Validations.ExactlyOneScope`) — either recurring
  (`is_recurring?: true`, happens every `weekday`, e.g. a Sunday "Culto")
  or one-off (`is_recurring?: false`, happens on `date`/`time`, e.g. "Retiro
  de jóvenes"). Purely informational unless `tracks_attendance?` is set.

  An organization-scoped event rolls up attendance from descendant `Group`s
  across *every* root-level `Group` in the organization (see
  `SgAdmin.Groups.Queries.DescendantGroupsByType.find_in_organization/2`) —
  for recurring events shared across many independent networks (e.g. 20
  "Red" networks all reporting into one "Reunión de Grupos Pequeños"),
  instead of needing one duplicate group-scoped event per network.

  When `tracks_attendance?` is true, the event declares which roster(s)
  should automatically contribute attendance to it — a `GroupType` (every
  matching descendant group's roster) and/or a `Title` at an exact scope
  (every profile holding that office there). At least one of
  `reporting_group_type_id` / `reporting_title_id` must be set in that case
  (see `SgAdmin.Groups.Validations.HasReportingSource`).

  A daily `AshOban` trigger scans active, tracked, recurring events matching
  today's weekday and, for each match, gets-or-creates this week's `Meeting`
  (see `generate_meeting`). A one-off tracked event's `Meeting` is generated
  on demand instead (there is no week to wait for), via the same action.

  See `SgAdmin.Groups.Changes.GenerateMeetingForEvent` for the generation
  logic and `SgAdmin.Groups.Queries.DescendantGroupsByType` for the
  hierarchy walk.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshOban, AshArchival.Resource, AshPaperTrail.Resource]

  postgres do
    table "events"
    repo SgAdmin.Repo

    references do
      reference :group, on_delete: :delete
      reference :organization, on_delete: :delete
      reference :reporting_title_scope_group, on_delete: :delete
    end

    identity_wheres_to_sql unique_group_weekday: "group_id IS NOT NULL AND archived_at IS NULL",
                           unique_organization_weekday: "organization_id IS NOT NULL"
  end

  oban do
    domain SgAdmin.Groups

    triggers do
      trigger :generate_meeting do
        action :generate_meeting

        where expr(
                is_recurring? == true and is_nil(archived_at) and tracks_attendance? == true and
                  weekday == ^(SgAdmin.LocalDate.today() |> Date.day_of_week())
              )

        scheduler_cron "0 6 * * *"
        worker_read_action :read
        queue :default
        worker_module_name SgAdmin.Groups.Event.AshOban.Worker.GenerateMeeting
        scheduler_module_name SgAdmin.Groups.Event.AshOban.Scheduler.GenerateMeeting
      end
    end
  end

  # Soft-archive instead of destroy (design_handoff_admin/PLAN.md Etapa 2).
  # Replaces the old `active?` flag — the design has only Activo / Archivado,
  # no separate "paused" state.
  archive do
    exclude_read_actions [:all_including_archived, :archived]
    exclude_destroy_actions [:delete_permanently]
  end

  # Registro de auditoría (design_handoff_admin §8, PLAN.md Etapa 9): quién
  # cambió qué. `:changes_only` guarda el valor nuevo por campo; el actor
  # (un `User`) queda enlazado en cada versión.
  paper_trail do
    change_tracking_mode :changes_only
    store_action_name? true
    ignore_attributes [:inserted_at, :updated_at]
    reference_source? false
    belongs_to_actor :user, SgAdmin.Accounts.User, domain: SgAdmin.Accounts
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      accept [
        :group_id,
        :organization_id,
        :title,
        :description,
        :is_recurring?,
        :date,
        :time,
        :weekday,
        :tracks_attendance?,
        :allow_visitors?,
        :defines_presence?,
        :reporting_group_type_id,
        :reporting_title_id,
        :reporting_title_scope_group_id
      ]

      validate SgAdmin.Groups.Validations.ValidateEventMode
      validate SgAdmin.Groups.Validations.HasReportingSource
      validate SgAdmin.Groups.Validations.ExactlyOneScope
      validate SgAdmin.Groups.Validations.SinglePresenceEvent
    end

    update :update do
      require_atomic? false

      accept [
        :title,
        :description,
        :date,
        :time,
        :weekday,
        :tracks_attendance?,
        :allow_visitors?,
        :defines_presence?,
        :reporting_group_type_id,
        :reporting_title_id,
        :reporting_title_scope_group_id
      ]

      validate SgAdmin.Groups.Validations.ValidateEventMode
      validate SgAdmin.Groups.Validations.HasReportingSource
      validate SgAdmin.Groups.Validations.SinglePresenceEvent
    end

    update :generate_meeting do
      require_atomic? false
      argument :week_date, :date, allow_nil?: true
      change SgAdmin.Groups.Changes.GenerateMeetingForEvent
    end

    read :all_including_archived do
      description "Both active and archived events — for the admin \"Todos\" segment."
      pagination keyset?: true, offset?: true, countable: true, required?: false
    end

    read :archived do
      filter expr(not is_nil(archived_at))
    end

    update :unarchive do
      require_atomic? false
      change set_attribute(:archived_at, nil)
      atomic_upgrade_with :archived
      validate SgAdmin.Groups.Validations.SinglePresenceEvent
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
      authorize_if {SgAdmin.Groups.Checks.ActorManagesGroupRecursively, roles: [:coordinator]}
    end

    policy action(:generate_meeting) do
      authorize_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :title, :string do
      allow_nil? true
      public? true
    end

    attribute :description, :string do
      allow_nil? true
      public? true
    end

    attribute :is_recurring?, :boolean do
      allow_nil? false
      public? true
    end

    attribute :date, :date do
      allow_nil? true
      public? true
    end

    attribute :time, :time do
      allow_nil? true
      public? true
    end

    attribute :weekday, :integer do
      allow_nil? true
      public? true
      constraints min: 1, max: 7
    end

    attribute :tracks_attendance?, :boolean do
      allow_nil? false
      default false
      public? true
    end

    attribute :allow_visitors?, :boolean do
      allow_nil? false
      default true
      public? true
    end

    # The one event whose average is this group type's headline attendance
    # figure. At most one active per `reporting_group_type_id` per
    # organization — see `Validations.SinglePresenceEvent`. Ordering/display
    # only; not the alerts trigger (PLAN.md Etapa 5).
    attribute :defines_presence?, :boolean do
      allow_nil? false
      default false
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :group, SgAdmin.Groups.Group do
      allow_nil? true
    end

    belongs_to :organization, SgAdmin.Groups.Organization do
      allow_nil? true
    end

    belongs_to :reporting_group_type, SgAdmin.Groups.GroupType do
      allow_nil? true
    end

    belongs_to :reporting_title, SgAdmin.Groups.Title do
      allow_nil? true
    end

    belongs_to :reporting_title_scope_group, SgAdmin.Groups.Group do
      allow_nil? true
    end
  end

  aggregates do
    # "Grupos" column in the admin events table (design_handoff_admin §3):
    # how many active groups of the reporting type this event reaches.
    count :reached_groups_count, [:reporting_group_type, :groups] do
      filter expr(is_nil(archived_at))
    end
  end

  identities do
    identity :unique_group_weekday, [:group_id, :weekday],
      where: expr(not is_nil(group_id) and is_nil(archived_at))
  end
end
