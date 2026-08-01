defmodule SgAdmin.Groups.Meeting do
  @moduledoc """
  A weekly meeting for one organizing `Group`, or directly for an
  `Organization` (exactly one of `group_id` / `organization_id`, see
  `SgAdmin.Groups.Validations.ExactlyOneScope`). `week_date` is always the
  Monday (ISO 8601 start of week) of the calendar week the meeting belongs
  to, so at most one `Meeting` exists per scope per week per event (see the
  `identities` below) — a group with two tracked events (e.g. "Culto" and
  "Reunión de oración") gets independent `Meeting`s even if their generated
  weeks coincide.

  Creating a group-scoped `Meeting` automatically attaches its own
  `group_id` as a `MeetingAttendanceGroup`, which creates an `Attendance`
  row (default `status: :unmarked`) for every active `Membership` of that
  group, so the attendance-capture screen only ever toggles existing rows.
  Further groups may be attached afterward so a single `Meeting` can carry
  attendance for multiple rosters at once — see
  `SgAdmin.Groups.MeetingAttendanceGroup`. An organization-scoped `Meeting`
  has no "own group" roster — its attendance comes entirely from attached
  groups (see `SgAdmin.Groups.Actions.AttachDescendantGroupsByType`).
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
      reference :organization, on_delete: :delete
      reference :event, on_delete: :nilify
    end

    identity_wheres_to_sql unique_group_week_event: "group_id IS NOT NULL",
                            unique_organization_week_event: "organization_id IS NOT NULL"
  end

  actions do
    defaults [:read, :destroy, update: [:visitor_count, :notes]]

    create :create do
      accept [:week_date, :visitor_count, :group_id, :organization_id, :event_id]
      validate SgAdmin.Groups.Validations.ExactlyOneScope
      change SgAdmin.Groups.Changes.AttachOwnGroupAsAttendanceSource
    end

    action :get_or_create_current, :struct do
      constraints instance_of: __MODULE__
      argument :group_id, :uuid, allow_nil?: false
      argument :week_date, :date, allow_nil?: true
      argument :event_id, :uuid, allow_nil?: true

      run SgAdmin.Groups.Actions.GetOrCreateCurrentMeeting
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
      allow_nil? true
      source_attribute :group_id
      destination_attribute :id
    end

    belongs_to :organization, SgAdmin.Groups.Organization do
      allow_nil? true
    end

    belongs_to :event, SgAdmin.Groups.Event do
      allow_nil? true
    end

    has_many :attendances, SgAdmin.Groups.Attendance

    has_many :meeting_attendance_groups, SgAdmin.Groups.MeetingAttendanceGroup
  end

  identities do
    identity :unique_group_week_event, [:group_id, :week_date, :event_id],
      nils_distinct?: false,
      where: expr(not is_nil(group_id))

    identity :unique_organization_week_event, [:organization_id, :week_date, :event_id],
      nils_distinct?: false,
      where: expr(not is_nil(organization_id))
  end
end
