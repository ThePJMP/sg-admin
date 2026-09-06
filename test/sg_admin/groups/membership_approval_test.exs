defmodule SgAdmin.Groups.MembershipApprovalTest do
  @moduledoc """
  Covers `GroupTypeSettings.member_creation_mode` and the resulting
  `Membership.approval_status` workflow: for the group's own leader,
  `:direct` creates an approved membership, `:requires_approval` creates a
  pending one, and `:disabled` blocks creation outright — while a leader of
  an *ancestor* group can always create directly as `:approved`, regardless
  of the mode, and is the only one who can `:approve`/`:reject` a pending
  membership (never the group's own leader, to prevent self-approval).
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, GroupType, Membership, Organization}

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

  defp create_organization!(admin) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: admin)
    |> Ash.create!()
  end

  defp create_group_type!(admin, organization_id, member_creation_mode) do
    GroupType
    |> Ash.Changeset.for_create(
      :create,
      %{
        name: "Celula #{System.unique_integer()}",
        organization_id: organization_id,
        settings: %{member_creation_mode: member_creation_mode}
      },
      actor: admin
    )
    |> Ash.create!()
  end

  defp create_group!(admin, attrs) do
    Group
    |> Ash.Changeset.for_create(:create, attrs, actor: admin)
    |> Ash.create!()
  end

  defp assign_leader!(admin, group, profile) do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, profile_id: profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()
  end

  # Builds a two-level hierarchy (`ancestor` > `group`) where `group`'s type
  # has the given `member_creation_mode`, with a distinct leader assigned to
  # each level.
  defp build_hierarchy!(mode) do
    admin = admin_actor()
    org = create_organization!(admin)
    ancestor = create_group!(admin, %{name: "Zona", organization_id: org.id})
    group_type = create_group_type!(admin, org.id, mode)

    group =
      create_group!(admin, %{
        name: "Celula",
        organization_id: org.id,
        parent_id: ancestor.id,
        group_type_id: group_type.id
      })

    {ancestor_leader, ancestor_leader_profile} = actor_with_profile!("Lider Ancestro")
    assign_leader!(admin, ancestor, ancestor_leader_profile)

    {group_leader, group_leader_profile} = actor_with_profile!("Lider Grupo")
    assign_leader!(admin, group, group_leader_profile)

    %{group: group, ancestor_leader: ancestor_leader, group_leader: group_leader}
  end

  defp create_membership(actor, group) do
    {_user, profile} = actor_with_profile!("Nuevo Miembro")

    Membership
    |> Ash.Changeset.for_create(:create, %{group_id: group.id, profile_id: profile.id},
      actor: actor
    )
    |> Ash.create()
  end

  describe ":direct mode (default)" do
    test "the group's own leader creates an approved membership" do
      %{group: group, group_leader: leader} = build_hierarchy!(:direct)

      assert {:ok, membership} = create_membership(leader, group)
      assert membership.approval_status == :approved
    end
  end

  describe ":requires_approval mode" do
    test "the group's own leader creates a pending membership" do
      %{group: group, group_leader: leader} = build_hierarchy!(:requires_approval)

      assert {:ok, membership} = create_membership(leader, group)
      assert membership.approval_status == :pending
    end

    test "an ancestor's leader creates an approved membership directly" do
      %{group: group, ancestor_leader: leader} = build_hierarchy!(:requires_approval)

      assert {:ok, membership} = create_membership(leader, group)
      assert membership.approval_status == :approved
    end

    test "the group's own leader cannot approve their own pending suggestion" do
      %{group: group, group_leader: leader} = build_hierarchy!(:requires_approval)
      {:ok, membership} = create_membership(leader, group)

      assert {:error, %Ash.Error.Forbidden{}} =
               membership
               |> Ash.Changeset.for_update(:approve, %{}, actor: leader)
               |> Ash.update()
    end

    test "an ancestor's leader can approve a pending suggestion" do
      %{group: group, group_leader: group_leader, ancestor_leader: ancestor_leader} =
        build_hierarchy!(:requires_approval)

      {:ok, membership} = create_membership(group_leader, group)

      assert {:ok, approved} =
               membership
               |> Ash.Changeset.for_update(:approve, %{}, actor: ancestor_leader)
               |> Ash.update()

      assert approved.approval_status == :approved
    end

    test "an ancestor's leader can reject a pending suggestion, keeping the row" do
      %{group: group, group_leader: group_leader, ancestor_leader: ancestor_leader} =
        build_hierarchy!(:requires_approval)

      {:ok, membership} = create_membership(group_leader, group)

      assert {:ok, rejected} =
               membership
               |> Ash.Changeset.for_update(:reject, %{}, actor: ancestor_leader)
               |> Ash.update()

      assert rejected.approval_status == :rejected
      assert {:ok, _} = Ash.get(Membership, membership.id, authorize?: false)
    end
  end

  describe ":disabled mode" do
    test "the group's own leader cannot create a membership at all" do
      %{group: group, group_leader: leader} = build_hierarchy!(:disabled)

      assert {:error, %Ash.Error.Invalid{}} = create_membership(leader, group)
    end

    test "an ancestor's leader can still create a membership directly" do
      %{group: group, ancestor_leader: leader} = build_hierarchy!(:disabled)

      assert {:ok, membership} = create_membership(leader, group)
      assert membership.approval_status == :approved
    end
  end

  describe "reading a pending membership" do
    test "both the group's own leader and an ancestor's leader can read it" do
      %{group: group, group_leader: group_leader, ancestor_leader: ancestor_leader} =
        build_hierarchy!(:requires_approval)

      {:ok, membership} = create_membership(group_leader, group)

      assert {:ok, _} = Ash.get(Membership, membership.id, actor: group_leader)
      assert {:ok, _} = Ash.get(Membership, membership.id, actor: ancestor_leader)
    end
  end
end
