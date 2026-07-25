defmodule SgAdmin.Groups.Event do
  @moduledoc """
  Declares an event for one organizing `Group` — either recurring
  (`is_recurring?: true`, happens every `weekday`, e.g. a Sunday "Culto")
  or one-off (`is_recurring?: false`, happens on `date`/`time`, e.g. "Retiro
  de jóvenes"). Purely informational unless `tracks_attendance?` is set.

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
    extensions: [AshOban]

  postgres do
    table "events"
    repo SgAdmin.Repo

    references do
      reference :group, on_delete: :delete
      reference :reporting_title_scope_group, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      accept [
        :group_id,
        :title,
        :description,
        :is_recurring?,
        :date,
        :time,
        :weekday,
        :active?,
        :tracks_attendance?,
        :allow_visitors?,
        :reporting_group_type_id,
        :reporting_title_id,
        :reporting_title_scope_group_id
      ]

      validate SgAdmin.Groups.Validations.ValidateEventMode
      validate SgAdmin.Groups.Validations.HasReportingSource
    end

    update :update do
      require_atomic? false

      accept [
        :title,
        :description,
        :date,
        :time,
        :weekday,
        :active?,
        :tracks_attendance?,
        :allow_visitors?,
        :reporting_group_type_id,
        :reporting_title_id,
        :reporting_title_scope_group_id
      ]

      validate SgAdmin.Groups.Validations.ValidateEventMode
      validate SgAdmin.Groups.Validations.HasReportingSource
    end

    update :generate_meeting do
      require_atomic? false
      change SgAdmin.Groups.Changes.GenerateMeetingForEvent
    end
  end

  policies do
    bypass SgAdmin.Groups.Checks.ActorIsAdmin do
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

  oban do
    domain SgAdmin.Groups

    triggers do
      trigger :generate_meeting do
        action :generate_meeting

        where expr(
                is_recurring? == true and active? == true and tracks_attendance? == true and
                  weekday == ^(Date.utc_today() |> Date.day_of_week())
              )

        scheduler_cron "0 6 * * *"
        worker_read_action :read
        queue :default
        worker_module_name SgAdmin.Groups.Event.AshOban.Worker.GenerateMeeting
        scheduler_module_name SgAdmin.Groups.Event.AshOban.Scheduler.GenerateMeeting
      end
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

    attribute :active?, :boolean do
      allow_nil? false
      default true
      public? true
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

    timestamps()
  end

  relationships do
    belongs_to :group, SgAdmin.Groups.Group do
      allow_nil? false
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

  identities do
    identity :unique_group_weekday, [:group_id, :weekday]
  end
end
