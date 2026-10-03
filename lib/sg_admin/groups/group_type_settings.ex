defmodule SgAdmin.Groups.GroupTypeSettings do
  @moduledoc """
  Embedded settings for a `GroupType`, stored as a single JSONB column.
  Add new settings here without requiring additional migrations.

  - `shows_nested_members?` — when true, the group's member list includes
    members from all descendant subgroups recursively, not just direct members.
    Useful for container types like Red or Zona where members live in subgroups.

  - `allow_direct_members?` — when false, the "Agregar miembro" button and
    the members section are hidden. Useful for pure container types that manage
    people exclusively through subgroups.

  - `member_creation_mode` — controls what happens when *this group type's own
    leader* (not a leader of an ancestor group) creates a `Membership`:
    `:direct` creates it as `:approved` immediately (today's behavior);
    `:requires_approval` creates it as `:pending`, requiring an ancestor
    group's leader to approve or reject it; `:disabled` blocks the group's
    own leader from creating memberships at all. A leader of an ancestor
    group can always create memberships as `:approved` directly, regardless
    of this setting — see `SgAdmin.Groups.Changes.EnforceMemberCreationMode`.

  - `allow_leader_subgroups?` — when false (default), only an admin can
    create a `Group` under a group of this type; its own leader cannot. Some
    organizations want leaders to be able to grow their own branch of the
    hierarchy (e.g. a Red leader creating Zonas), others want structural
    changes reserved for an admin — see
    `SgAdmin.Groups.Changes.EnforceSubgroupCreationSetting`. A leader of an
    ancestor group is unaffected either way, same reasoning as
    `member_creation_mode`.

  - `exclusive_membership?` — when true, a `Profile` can only hold one
    active, approved `Membership` in a group of this type at a time;
    creating (or reactivating/approving) a second one in a different group
    of the same type fails. Useful for types like "Red" or "Zona" where
    belonging to more than one at once doesn't make sense; off by default
    since most types (e.g. "Ministerio") allow it. See
    `SgAdmin.Groups.Validations.EnforceExclusiveMembership`.

  - `follow_up_assignable?` — when true (default), a leader of a group of this
    type can be made the owner (`responsable`) of a `FollowUpCase`
    (`ETAPA_10.md` §4). Turn it off for types whose leaders don't do
    follow-up — a "Mentoreo" type, or pure containers like Red/Zona. Only
    gates *new* assignments: someone who already owns a case keeps it. A
    person who leads groups of several types counts as long as one of them
    has this on. See `SgAdmin.FollowUp.EligibleOwners`.

  - `member_label` / `sub_leader_label` / `leader_label` / `coordinator_label`
    — optional per-`GroupType` display names for each `Membership.role`
    (e.g. "Discípulo" instead of "Miembro" for a "Mentoría" type). Purely
    cosmetic: `Membership.role` itself stays one of the four fixed atoms
    everywhere in policies/business logic — only the rendered text changes.
    `nil`/blank falls back to the generic Spanish label. See
    `RoleLabels.role_label/2` in the web layer.
  """
  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute :shows_nested_members?, :boolean do
      default false
      public? true
    end

    attribute :allow_direct_members?, :boolean do
      default true
      public? true
    end

    attribute :member_creation_mode, :atom do
      constraints one_of: [:direct, :requires_approval, :disabled]
      default :direct
      public? true
    end

    attribute :allow_leader_subgroups?, :boolean do
      default false
      public? true
    end

    attribute :exclusive_membership?, :boolean do
      default false
      public? true
    end

    attribute :follow_up_assignable?, :boolean do
      default true
      public? true
    end

    attribute :member_label, :string do
      public? true
    end

    attribute :sub_leader_label, :string do
      public? true
    end

    attribute :leader_label, :string do
      public? true
    end

    attribute :coordinator_label, :string do
      public? true
    end
  end
end
