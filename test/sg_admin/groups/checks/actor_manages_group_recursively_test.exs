defmodule SgAdmin.Groups.Checks.ActorManagesGroupRecursivelyTest do
  @moduledoc """
  Unit tests for the plain-function API of the hierarchy checks
  (`relation/3`, `managed_group_ids/2`): `:self` vs `:ancestor` vs `:none`,
  role filtering, nil-safety, and the 10-hop walk limit that bounds the tree.
  """
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.Groups.Checks.{ActorManagesGroupRecursively, ActorManagesMembershipGroup}
  alias SgAdmin.Groups.Group

  defp child!(parent, name) do
    Ash.Seed.seed!(Group, %{
      name: name,
      organization_id: parent.organization_id,
      parent_id: parent.id
    })
  end

  defp chain!(root, depth) do
    Enum.scan(1..depth, root, fn i, parent -> child!(parent, "Nivel #{i}") end)
  end

  setup do
    admin = admin_actor()
    root = create_group!(admin, "Raíz")
    {_user, leader} = leader_of!(admin, root)
    %{admin: admin, root: root, leader: leader}
  end

  describe "relation/3" do
    test ":self, :ancestor and :none", %{admin: admin, root: root, leader: leader} do
      [child] = chain!(root, 1)
      other = create_group!(admin, "Otra")

      assert ActorManagesGroupRecursively.relation(root.id, leader.id) == :self
      assert ActorManagesGroupRecursively.relation(child.id, leader.id) == :ancestor
      assert ActorManagesGroupRecursively.relation(other.id, leader.id) == :none
    end

    test "is nil-safe", %{root: root, leader: leader} do
      assert ActorManagesGroupRecursively.relation(nil, leader.id) == :none
      assert ActorManagesGroupRecursively.relation(root.id, nil) == :none
    end

    test "a plain member does not lead", %{admin: admin, root: root} do
      member = Ash.Seed.seed!(Profile, %{name: "Miembro"})
      add_member!(admin, root, member)

      assert ActorManagesGroupRecursively.relation(root.id, member.id) == :none
    end

    test "roles can be narrowed", %{root: root, leader: leader} do
      assert ActorManagesGroupRecursively.relation(root.id, leader.id, [:coordinator]) == :none
    end

    test "the walk stops after 10 hops", %{root: root, leader: leader} do
      nodes = chain!(root, 12)

      assert ActorManagesGroupRecursively.relation(Enum.at(nodes, 4).id, leader.id) == :ancestor
      assert ActorManagesGroupRecursively.relation(List.last(nodes).id, leader.id) == :none
    end
  end

  describe "managed_group_ids/2" do
    test "returns led groups plus all descendants", %{root: root, leader: leader} do
      nodes = chain!(root, 3)

      assert Enum.sort(ActorManagesMembershipGroup.managed_group_ids(leader.id)) ==
               Enum.sort([root.id | Enum.map(nodes, & &1.id)])
    end

    test "is empty for nil and for a profile that leads nothing" do
      nobody = Ash.Seed.seed!(Profile, %{name: "Nadie"})

      assert ActorManagesMembershipGroup.managed_group_ids(nil) == []
      assert ActorManagesMembershipGroup.managed_group_ids(nobody.id) == []
    end

    test "stops descending after 10 hops", %{root: root, leader: leader} do
      nodes = chain!(root, 12)
      ids = ActorManagesMembershipGroup.managed_group_ids(leader.id)

      assert Enum.at(nodes, 9).id in ids
      refute List.last(nodes).id in ids
    end
  end
end
