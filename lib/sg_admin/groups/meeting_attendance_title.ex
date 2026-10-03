defmodule SgAdmin.Groups.MeetingAttendanceTitle do
  @moduledoc """
  Join resource: attaches every `Profile` holding a `Title` at (or under,
  see `scope_group_id`) a given `Group` as a source of attendance for a
  `Meeting` — the `Title` equivalent of `MeetingAttendanceGroup`. Creating
  one generates an `Attendance` row for every matching `ProfileTitle`,
  alongside any other rosters already attached to the same `meeting`.

  This is how a transversal church office (e.g. "Anciano") gets convened
  to a meeting without needing a dedicated `Group`/`Membership` roster: a
  meeting organized by "Red Juvenil" attaching `title: Anciano,
  scope_group_id: red_juvenil.id` pulls in exactly the profiles holding
  that office at that scope — not every "Anciano" in the organization,
  and not profiles holding the title at an unrelated scope.

  Only whoever manages the meeting's organizing group may attach or detach
  titles here, same as `MeetingAttendanceGroup` — see
  `SgAdmin.Groups.Checks.ActorManagesGroupRecursively`.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "meeting_attendance_titles"
    repo SgAdmin.Repo

    references do
      reference :meeting, on_delete: :delete
      reference :scope_group, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy]

    create :create do
      accept [:meeting_id, :title_id, :scope_group_id]
      change SgAdmin.Groups.Changes.GenerateAttendancesForTitle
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
  end

  attributes do
    uuid_primary_key :id

    timestamps()
  end

  relationships do
    belongs_to :meeting, SgAdmin.Groups.Meeting do
      allow_nil? false
    end

    belongs_to :title, SgAdmin.Groups.Title do
      allow_nil? false
    end

    belongs_to :scope_group, SgAdmin.Groups.Group do
      allow_nil? true
    end
  end

  identities do
    identity :unique_meeting_title_scope, [:meeting_id, :title_id, :scope_group_id] do
      nils_distinct? false
    end
  end
end
