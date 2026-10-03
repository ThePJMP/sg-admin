defmodule SgAdmin.Groups.MeetingAttendanceGroup do
  @moduledoc """
  Join resource: attaches a `Group`'s roster to a `Meeting` as a source of
  attendance. Creating one generates an `Attendance` row for every active
  `Membership` of the attached `group`, alongside any other groups already
  attached to the same `meeting`.

  A `Meeting`'s `create` action auto-attaches its own `group_id` this way,
  so the common case (a cell's weekly meeting tracking its own members) is
  unchanged. The added capability is attaching further groups manually — an
  organization-wide meeting (e.g. a Sunday service) can have several
  mentor-discipleship groups each contribute their own attendance roster to
  the same meeting, without merging them into a single combined list.

  Only whoever manages the meeting's organizing group (`meeting.group_id`)
  may attach or detach groups here — not whoever manages the group being
  attached — since attaching mutates another group's data (it generates
  `Attendance` rows for that group's members) and is a decision about the
  event's configuration. See
  `SgAdmin.Groups.Checks.ActorManagesGroupRecursively`.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "meeting_attendance_groups"
    repo SgAdmin.Repo

    references do
      reference :meeting, on_delete: :delete
      reference :group, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      accept [:meeting_id, :group_id]
      change SgAdmin.Groups.Changes.GenerateAttendancesForGroup
    end

    update :update do
      accept [:visitor_count]
      require_atomic? false
    end

    update :skip do
      accept []
      change set_attribute(:skipped?, true)
    end

    update :restore do
      accept []
      change set_attribute(:skipped?, false)
    end
  end

  policies do
    bypass SgAdmin.Accounts.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action_type([:create, :destroy]) do
      authorize_if SgAdmin.Groups.Checks.ActorManagesGroupRecursively
    end

    policy action_type(:update) do
      authorize_if SgAdmin.Groups.Checks.ActorManagesGroupRecursively
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :visitor_count, :integer do
      allow_nil? false
      default 0
      public? true
    end

    attribute :skipped?, :boolean do
      allow_nil? false
      default false
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :meeting, SgAdmin.Groups.Meeting do
      allow_nil? false
    end

    belongs_to :group, SgAdmin.Groups.Group do
      allow_nil? false
    end
  end

  identities do
    identity :unique_meeting_group, [:meeting_id, :group_id]
  end
end
