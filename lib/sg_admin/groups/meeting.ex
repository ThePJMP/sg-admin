defmodule SgAdmin.Groups.Meeting do
  @moduledoc """
  A group's weekly meeting. `week_date` is always the Monday (ISO 8601
  start of week) of the calendar week the meeting belongs to, so at most
  one `Meeting` exists per group per week per event (see
  `unique_group_week_event` below) — a group with two tracked events (e.g.
  "Culto" and "Reunión de oración") gets independent `Meeting`s even if
  their generated weeks coincide.

  Creating a `Meeting` automatically attaches its own `group_id` as a
  `MeetingAttendanceGroup`, which creates an `Attendance` row (default
  `status: :unmarked`) for every active `Membership` of that group, so the
  attendance-capture screen only ever toggles existing rows. Further groups
  may be attached afterward so a single `Meeting` can carry attendance for
  multiple rosters at once — see `SgAdmin.Groups.MeetingAttendanceGroup`.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "meetings"
    repo SgAdmin.Repo

    references do
      reference :group, on_delete: :delete
      reference :event, on_delete: :nilify
    end
  end

  actions do
    defaults [:read, :destroy, update: [:visitor_count, :notes]]

    create :create do
      accept [:week_date, :visitor_count, :group_id, :event_id]
      change SgAdmin.Groups.Changes.AttachOwnGroupAsAttendanceSource
    end

    action :get_or_create_current, :struct do
      constraints instance_of: __MODULE__
      argument :group_id, :uuid, allow_nil?: false
      argument :week_date, :date, allow_nil?: true
      argument :event_id, :uuid, allow_nil?: true

      run SgAdmin.Groups.Actions.GetOrCreateCurrentMeeting
    end

    update :attach_event do
      require_atomic? false
      accept [:event_id]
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
      authorize_if SgAdmin.Groups.Checks.ActorManagesGroupRecursively
    end

    policy action(:get_or_create_current) do
      authorize_if SgAdmin.Groups.Checks.ActorManagesGroupRecursively
    end

    policy action(:attach_event) do
      authorize_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :week_date, :date do
      allow_nil? false
      public? true
    end

    attribute :visitor_count, :integer do
      allow_nil? false
      default 0
      public? true
    end

    attribute :notes, :string do
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :group, SgAdmin.Groups.Group do
      allow_nil? false
      source_attribute :group_id
      destination_attribute :id
    end

    belongs_to :event, SgAdmin.Groups.Event do
      allow_nil? true
    end

    has_many :attendances, SgAdmin.Groups.Attendance

    has_many :meeting_attendance_groups, SgAdmin.Groups.MeetingAttendanceGroup
  end

  identities do
    identity :unique_group_week_event, [:group_id, :week_date, :event_id], nils_distinct?: false
  end
end
