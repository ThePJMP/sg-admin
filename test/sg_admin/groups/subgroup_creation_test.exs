defmodule SgAdmin.Groups.SubgroupCreationTest do
  @moduledoc """
  Covers `GroupTypeSettings.allow_leader_subgroups?` and its effect on
  `Group`'s `:create` policy: by default, only an admin can create a group
  under a given parent; when the parent's `GroupType` sets
  `allow_leader_subgroups?: true`, the parent's own leader can too — while a
  leader of an *ancestor* group could always do it regardless, same
  reasoning as `member_creation_mode` in
  `SgAdmin.Groups.MembershipApprovalTest`.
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

  defp create_group_type!(admin, organization_id, allow_leader_subgroups?) do
    GroupType
    |> Ash.Changeset.for_create(
      :create,
      %{
        name: "Red #{System.unique_integer()}",
        organization_id: organization_id,
        settings: %{allow_leader_subgroups?: allow_leader_subgroups?}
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

  # Builds a two-level hierarchy (`ancestor` > `parent`) where `parent`'s
  # type has the given `allow_leader_subgroups?`, with a distinct leader
  # assigned to each level.
  defp build_hierarchy!(allow_leader_subgroups?) do
    admin = admin_actor()
    org = create_organization!(admin)
    ancestor = create_group!(admin, %{name: "Organización Madre", organization_id: org.id})
    group_type = create_group_type!(admin, org.id, allow_leader_subgroups?)

    parent =
      create_group!(admin, %{
        name: "Red",
        organization_id: org.id,
        parent_id: ancestor.id,
        group_type_id: group_type.id
      })

    {ancestor_leader, ancestor_leader_profile} = actor_with_profile!("Lider Ancestro")
    assign_leader!(admin, ancestor, ancestor_leader_profile)

    {parent_leader, parent_leader_profile} = actor_with_profile!("Lider Red")
    assign_leader!(admin, parent, parent_leader_profile)

    %{
      organization: org,
      parent: parent,
      ancestor_leader: ancestor_leader,
      parent_leader: parent_leader
    }
  end

  defp create_subgroup(actor, org, parent) do
    Group
    |> Ash.Changeset.for_create(
      :create,
      %{name: "Zona", organization_id: org.id, parent_id: parent.id},
      actor: actor
    )
    |> Ash.create()
  end

  describe "allow_leader_subgroups?: false (default)" do
    test "the parent's own leader cannot create a subgroup" do
      %{organization: org, parent: parent, parent_leader: leader} = build_hierarchy!(false)

      assert {:error, %Ash.Error.Invalid{}} = create_subgroup(leader, org, parent)
    end

    test "an ancestor's leader can still create a subgroup directly" do
      %{organization: org, parent: parent, ancestor_leader: leader} = build_hierarchy!(false)

      assert {:ok, _subgroup} = create_subgroup(leader, org, parent)
    end

    test "an admin can still create a subgroup" do
      %{organization: org, parent: parent} = build_hierarchy!(false)
      admin = admin_actor()

      assert {:ok, _subgroup} = create_subgroup(admin, org, parent)
    end
  end

  describe "allow_leader_subgroups?: true" do
    test "the parent's own leader can create a subgroup directly" do
      %{organization: org, parent: parent, parent_leader: leader} = build_hierarchy!(true)

      assert {:ok, subgroup} = create_subgroup(leader, org, parent)
      assert subgroup.parent_id == parent.id
    end
  end

  test "a root group (no parent) still requires an admin regardless of the setting" do
    leader_actor = actor_with_profile!("Lider Suelto") |> elem(0)
    admin = admin_actor()
    org = create_organization!(admin)

    assert {:error, %Ash.Error.Forbidden{}} =
             Group
             |> Ash.Changeset.for_create(:create, %{name: "Red Raíz", organization_id: org.id},
               actor: leader_actor
             )
             |> Ash.create()
  end
end
