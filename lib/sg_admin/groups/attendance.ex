defmodule SgAdmin.Groups.Attendance do
  @moduledoc """
  Whether a `Profile` was present, absent, or justified-absent at a
  `Meeting`. Rows are created automatically when a roster is attached to a
  `Meeting` — either a `Group`'s active memberships (see
  `MeetingAttendanceGroup`) or a `Title`'s scoped grants (see
  `MeetingAttendanceTitle`) — so the attendance-capture screen only ever
  updates existing rows.

  Points at `profile_id` directly rather than `membership_id`: a `Title`
  grant has no `Membership` to anchor to (holding a church office is
  independent of belonging to any particular group's roster — see
  `SgAdmin.Groups.ProfileTitle`), so `Attendance` needed a representation
  that works for both sources. `source_meeting_attendance_group_id` /
  `source_meeting_attendance_title_id` record which attached roster
  generated the row, purely so the capture screen can still group/label
  rows by section the way it could when `membership.group` was available;
  exactly one is set, matching how the row was generated.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "attendances"
    repo SgAdmin.Repo

    references do
      reference :meeting, on_delete: :delete
      reference :source_meeting_attendance_group, on_delete: :delete
      reference :source_meeting_attendance_title, on_delete: :delete
      reference :marked_by, on_delete: :nilify
      reference :reason, on_delete: :nilify
    end
  end

  actions do
    defaults [
      :read,
      :destroy,
      create: [
        :status,
        :meeting_id,
        :profile_id,
        :source_meeting_attendance_group_id,
        :source_meeting_attendance_title_id
      ]
    ]

    update :set_status do
      # `:absence_reason` (atom) is transitional — the capture flow still sends
      # it; `ResolveAbsenceReasonId` maps it to `absence_reason_id`. PLAN.md
      # Etapa 8, second commit drops the atom.
      accept [:status, :absence_reason, :absence_reason_id, :absence_reason_note]
      require_atomic? false
      change SgAdmin.Groups.Changes.ResolveAbsenceReasonId
      change SgAdmin.Groups.Changes.StampAttendanceMarker
    end

    update :reassign_to do
      description "Repoints this row to another Profile during a duplicate merge (`SgAdmin.Accounts.Profile.merge_into`). Runs without the marker/status changes of `:update`."
      accept []
      require_atomic? false
      argument :profile_id, :uuid, allow_nil?: false
      change set_attribute(:profile_id, arg(:profile_id))
    end

    update :update do
      accept [:status, :absence_reason, :absence_reason_id, :absence_reason_note]
      require_atomic? false
      change SgAdmin.Groups.Changes.ResolveAbsenceReasonId
      change SgAdmin.Groups.Changes.StampAttendanceMarker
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
  end

  attributes do
    uuid_primary_key :id

    attribute :status, :atom do
      constraints one_of: [:unmarked, :present, :absent, :justified]
      allow_nil? false
      default :unmarked
      public? true
    end

    # Transitional (PLAN.md Etapa 8): the capture flow still writes this atom,
    # `Changes.ResolveAbsenceReasonId` mirrors it onto `absence_reason_id`,
    # and the read side (alerts, reports) reads only the relationship. The
    # second commit of the etapa removes this attribute.
    attribute :absence_reason, :atom do
      constraints one_of: [:illness, :travel, :work_or_study, :family, :other]
      public? true
    end

    attribute :absence_reason_note, :string do
      public? true
    end

    # Set by `Changes.StampAttendanceMarker` on every status change, from the
    # actor's profile — never client-accepted.
    attribute :marked_at, :utc_datetime_usec do
      public? true
      writable? false
    end

    timestamps()
  end

  relationships do
    belongs_to :meeting, SgAdmin.Groups.Meeting do
      allow_nil? false
    end

    belongs_to :profile, SgAdmin.Accounts.Profile do
      allow_nil? false
    end

    belongs_to :source_meeting_attendance_group, SgAdmin.Groups.MeetingAttendanceGroup do
      allow_nil? true
    end

    belongs_to :source_meeting_attendance_title, SgAdmin.Groups.MeetingAttendanceTitle do
      allow_nil? true
    end

    # The reason a `:justified` absence was marked (PLAN.md Etapa 8). Its
    # `breaks_streak?` is what the alert engine reads, not `status`. Named
    # `reason` to avoid clashing with the transitional `absence_reason` atom;
    # the column is `absence_reason_id`.
    belongs_to :reason, SgAdmin.Groups.AbsenceReason do
      source_attribute :absence_reason_id
      allow_nil? true
    end

    # Who last set this row's status. Populated by
    # `Changes.StampAttendanceMarker` from the actor's profile.
    belongs_to :marked_by, SgAdmin.Accounts.Profile do
      source_attribute :marked_by_profile_id
      attribute_writable? false
      allow_nil? true
    end
  end

  identities do
    identity :unique_meeting_profile, [:meeting_id, :profile_id]
  end
end
