defmodule SgAdmin.Groups.Membership do
  @moduledoc """
  Unifies what used to be `Member` and `GroupLeader` (and later,
  `NetworkLeader`/`ZoneLeader`): a `Profile`'s relationship to a `Group` —
  network, zone, small group, ministry, whatever — with a `role`
  (`:member`, `:leader`, or `:coordinator`) and an `active`
  flag. One row per profile per group — role changes happen via `:update`,
  not by creating a second row (see `unique_profile_group` below). Any role
  is valid at any group type; there's no per-level restriction, and a group
  may have any number of leaders.

  `label` and `responsible?` are deliberately *not* roles: `label` is a free
  display title ("Sublíder", "Anfitrión") that never feeds a policy, and
  `responsible?` marks the group's point person (shown first, default owner
  of public signups) without granting or removing any permission.

  `active` and `approval_status` are independent axes: `active` is whether
  the person is currently in the group (toggled off when someone leaves,
  without deleting the row); `approval_status` is whether *this signup* was
  validated by a leader above the group, per
  `GroupTypeSettings.member_creation_mode` — see
  `SgAdmin.Groups.Changes.EnforceMemberCreationMode`. A `:pending` or
  `:rejected` membership is excluded from official counts/attendance even
  if `active` is true.

  `kind` is a third, orthogonal axis (added for invitado tracking): `:guest`
  is someone the group is following who isn't a member yet and may never
  become one — unlike `:pending`, a guest is never waiting on anyone's
  approval (`EnforceMemberCreationMode` skips the mode restriction and
  approval workflow entirely for guests — always `:approved`, same
  authorization scope as adding a member) and is never blocked by
  `member_creation_mode: :disabled` either. A guest *does* get `Attendance`
  rows generated and appears in the capture roster like anyone else — the
  point is to see whether they keep coming — but is excluded from "official"
  roster counts (`Group.active_members_count`, `SubtreeMemberCount`) the
  same way a pending membership is. `:convert_to_member` promotes a guest,
  running the same `member_creation_mode` logic a fresh membership would.

  A `GroupType` may also set `settings.exclusive_membership?`, restricting a
  profile to one active+approved `Membership` per type at a time — see
  `SgAdmin.Groups.Validations.EnforceExclusiveMembership`.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshPaperTrail.Resource]

  postgres do
    table "memberships"
    repo SgAdmin.Repo

    references do
      reference :group, on_delete: :delete
    end
  end

  # Registro de auditoría (design_handoff_admin §8, PLAN.md Etapa 9): quién
  # entró o salió de un grupo, cambios de rol y de aprobación. `Membership`
  # no es archival — `reference_source? false` conserva la versión aunque la
  # fila se borre de verdad.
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
      accept [:role, :active, :kind, :label, :responsible?, :profile_id, :group_id]
      change SgAdmin.Groups.Changes.ClearResponsibleForMembers
      change SgAdmin.Groups.Changes.EnforceMemberCreationMode
      validate SgAdmin.Groups.Validations.EnforceExclusiveMembership
      change SgAdmin.Groups.Changes.AddToCurrentWeekAttendances
    end

    update :update do
      accept [:role, :active, :label, :responsible?]
      require_atomic? false
      change SgAdmin.Groups.Changes.ClearResponsibleForMembers
      validate SgAdmin.Groups.Validations.EnforceExclusiveMembership
      change SgAdmin.Groups.Changes.AddToCurrentWeekAttendances
    end

    update :approve do
      accept []
      require_atomic? false
      change set_attribute(:approval_status, :approved)
      validate SgAdmin.Groups.Validations.EnforceExclusiveMembership
      change SgAdmin.Groups.Changes.AddToCurrentWeekAttendances
    end

    update :reject do
      accept []
      change set_attribute(:approval_status, :rejected)
    end

    update :convert_to_member do
      description "Promotes a :guest to a real :member, running member_creation_mode as if this were a fresh membership."
      accept []
      require_atomic? false
      change set_attribute(:kind, :member)
      change SgAdmin.Groups.Changes.EnforceMemberCreationMode
      validate SgAdmin.Groups.Validations.EnforceExclusiveMembership
      change SgAdmin.Groups.Changes.AddToCurrentWeekAttendances
    end

    update :reassign_to do
      description "Repoints this membership to another Profile during a duplicate merge (`SgAdmin.Accounts.Profile.merge_into`). Skips `EnforceExclusiveMembership` — the merge resolves same-group collisions itself before calling this."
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
      authorize_if SgAdmin.Groups.Checks.ActorManagesMembershipGroup
    end

    policy action([:approve, :reject]) do
      authorize_if {SgAdmin.Groups.Checks.ActorManagesGroupRecursively, relation: :ancestor}
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if SgAdmin.Groups.Checks.ActorManagesGroupRecursively
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :role, :atom do
      constraints one_of: [:member, :leader, :coordinator]
      allow_nil? false
      default :member
      public? true
    end

    attribute :label, :string do
      public? true
    end

    attribute :responsible?, :boolean do
      allow_nil? false
      default false
      public? true
    end

    attribute :active, :boolean do
      allow_nil? false
      default true
      public? true
    end

    attribute :approval_status, :atom do
      constraints one_of: [:pending, :approved, :rejected]
      allow_nil? false
      default :approved
      public? true
    end

    attribute :kind, :atom do
      constraints one_of: [:member, :guest]
      allow_nil? false
      default :member
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :profile, SgAdmin.Accounts.Profile do
      allow_nil? false
    end

    belongs_to :group, SgAdmin.Groups.Group do
      allow_nil? false
      source_attribute :group_id
      destination_attribute :id
    end
  end

  identities do
    identity :unique_profile_group, [:profile_id, :group_id]
  end
end
