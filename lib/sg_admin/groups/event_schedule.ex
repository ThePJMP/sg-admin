defmodule SgAdmin.Groups.EventSchedule do
  @moduledoc """
  Declares a recurring weekly event for one organizing `Group` (e.g. a
  Sunday "Culto"): which `weekday` it happens on, whether visitor counting
  applies, and which `GroupType` should automatically contribute attendance
  rosters to it.

  A daily `AshOban` trigger scans active schedules matching today's weekday
  and, for each match, gets-or-creates this week's `Meeting` for `group_id`
  then attaches every descendant group (walked recursively via `parent_id`,
  see `SgAdmin.Groups.Queries.DescendantGroupsByType`) whose `group_type_id`
  matches `reporting_group_type_id` as a `MeetingAttendanceGroup` — so a
  Culto with 50 mentor-discipleship groups doesn't need each one attached by
  hand every week. A group created after the week's `Meeting` already
  exists is picked up on the next day's run, not retroactively.

  See `SgAdmin.Groups.Actions.GenerateScheduledMeeting` for the generation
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
    table "event_schedules"
    repo SgAdmin.Repo
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      accept [:group_id, :reporting_group_type_id, :weekday, :active?, :allow_visitors?]
    end

    update :update do
      accept [:reporting_group_type_id, :weekday, :active?, :allow_visitors?]
    end

    update :generate_scheduled_meeting do
      require_atomic? false
      change SgAdmin.Groups.Changes.GenerateScheduledMeeting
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

    policy action(:generate_scheduled_meeting) do
      authorize_if always()
    end
  end

  oban do
    domain SgAdmin.Groups

    triggers do
      trigger :generate_scheduled_meeting do
        action :generate_scheduled_meeting
        where expr(active? == true and weekday == ^(Date.utc_today() |> Date.day_of_week()))
        scheduler_cron "0 6 * * *"
        worker_read_action :read
        queue :default
        worker_module_name SgAdmin.Groups.EventSchedule.AshOban.Worker.GenerateScheduledMeeting
        scheduler_module_name SgAdmin.Groups.EventSchedule.AshOban.Scheduler.GenerateScheduledMeeting
      end
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :weekday, :integer do
      allow_nil? false
      public? true
      constraints min: 1, max: 7
    end

    attribute :active?, :boolean do
      allow_nil? false
      default true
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
      allow_nil? false
    end
  end

  identities do
    identity :unique_group_weekday, [:group_id, :weekday]
  end
end
