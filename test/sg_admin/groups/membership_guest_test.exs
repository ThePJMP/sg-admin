defmodule SgAdmin.Groups.MembershipGuestTest do
  @moduledoc """
  Covers `Membership.kind` (invitado tracking): a `:guest` skips
  `member_creation_mode`/approval entirely (always `:approved`, any role
  forced to `:member`, same authorization scope as adding a real member),
  is excluded from `Group.active_members_count` and
  `Queries.SubtreeMemberCount`, and `:convert_to_member` promotes it,
  running the mode logic a fresh membership would have.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Group, GroupType, Membership, Organization}
  alias SgAdmin.Groups.Queries.SubtreeMemberCount

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp actor_with_profile!(name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})
    {user, profile}
  end

  defp build_hierarchy!(mode) do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Test Org"}, actor: admin)
      |> Ash.create!()

    ancestor =
      Group
      |> Ash.Changeset.for_create(:create, %{name: "Zona", organization_id: org.id}, actor: admin)
      |> Ash.create!()

    group_type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Celula #{System.unique_integer()}",
          organization_id: org.id,
          settings: %{member_creation_mode: mode}
        },
        actor: admin
      )
      |> Ash.create!()

    group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Celula",
          organization_id: org.id,
          parent_id: ancestor.id,
          group_type_id: group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    {ancestor_leader, ancestor_leader_profile} = actor_with_profile!("Lider Ancestro")

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: ancestor.id, profile_id: ancestor_leader_profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    {group_leader, group_leader_profile} = actor_with_profile!("Lider Grupo")

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, profile_id: group_leader_profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    %{
      admin: admin,
      org: org,
      group: group,
      ancestor: ancestor,
      ancestor_leader: ancestor_leader,
      group_leader: group_leader
    }
  end

  defp add_guest(actor, group, name \\ "Invitado") do
    {_user, profile} = actor_with_profile!(name)

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, profile_id: profile.id, kind: :guest},
      actor: actor
    )
    |> Ash.create()
  end

  describe "adding a guest" do
    test "is always approved, regardless of member_creation_mode" do
      %{group: group, group_leader: leader} = build_hierarchy!(:requires_approval)

      assert {:ok, guest} = add_guest(leader, group)
      assert guest.approval_status == :approved
      assert guest.kind == :guest
    end

    test "is not blocked by member_creation_mode: :disabled" do
      %{group: group, group_leader: leader} = build_hierarchy!(:disabled)

      assert {:ok, guest} = add_guest(leader, group)
      assert guest.approval_status == :approved
    end

    test "forces role to :member even if something else is passed" do
      %{group: group, group_leader: leader} = build_hierarchy!(:direct)
      {_user, profile} = actor_with_profile!("Invitado")

      assert {:ok, guest} =
               Membership
               |> Ash.Changeset.for_create(
                 :create,
                 %{group_id: group.id, profile_id: profile.id, kind: :guest, role: :leader},
                 actor: leader
               )
               |> Ash.create()

      assert guest.role == :member
    end

    test "an ancestor's leader can also add one, same scope as a member" do
      %{group: group, ancestor_leader: leader} = build_hierarchy!(:direct)

      assert {:ok, _guest} = add_guest(leader, group)
    end

    test "an unrelated actor cannot add one" do
      %{group: group} = build_hierarchy!(:direct)
      {outsider, _profile} = actor_with_profile!("Outsider")

      assert {:error, %Ash.Error.Forbidden{}} = add_guest(outsider, group)
    end
  end

  describe "official counts exclude guests" do
    test "Group.active_members_count" do
      %{admin: admin, group: group, group_leader: leader} = build_hierarchy!(:direct)
      {:ok, _guest} = add_guest(leader, group)

      loaded = Ash.load!(group, :active_members_count, actor: admin)
      # only the leader membership counts; the guest doesn't.
      assert loaded.active_members_count == 1
    end

    test "SubtreeMemberCount.count/1" do
      %{group: group, ancestor: ancestor, group_leader: leader} = build_hierarchy!(:direct)
      before_count = SubtreeMemberCount.count(ancestor.id)

      {:ok, _guest} = add_guest(leader, group)

      # ancestor_leader (member of `ancestor`) + group_leader (member of the
      # descendant `group`) count; the guest doesn't change the total.
      assert SubtreeMemberCount.count(ancestor.id) == before_count
    end
  end

  describe "convert_to_member" do
    test "promotes a guest to an approved member under :direct mode" do
      %{group: group, group_leader: leader} = build_hierarchy!(:direct)
      {:ok, guest} = add_guest(leader, group)

      converted = Groups.convert_guest_to_member!(guest, actor: leader)

      assert converted.kind == :member
      assert converted.approval_status == :approved
    end

    test "promoting under :requires_approval creates a pending membership" do
      %{group: group, group_leader: leader} = build_hierarchy!(:requires_approval)
      {:ok, guest} = add_guest(leader, group)

      converted = Groups.convert_guest_to_member!(guest, actor: leader)

      assert converted.kind == :member
      assert converted.approval_status == :pending
    end
  end
end
