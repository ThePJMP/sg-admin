defmodule SgAdmin.Groups.Queries.DescendantGroupsByTypeTest do
  @moduledoc """
  Characterizes `find/2` (subtree walk from one root) before adding
  `find_in_organization/2`, which fans the same walk out across every
  root-level `Group` in an `Organization` — the "filter by type across the
  whole org" case that `find/2` alone can't answer since it only ever sees
  one root's subtree.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, GroupType, GroupTypeNesting, Organization}
  alias SgAdmin.Groups.Queries.DescendantGroupsByType

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp create_organization!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
    |> Ash.create!()
  end

  defp create_group_type!(actor, name, organization_id: org_id) do
    GroupType
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, organization_id: org_id, allow_root?: true},
      actor: actor
    )
    |> Ash.create!()
  end

  defp create_group!(actor, name,
         parent_id: parent_id,
         organization_id: org_id,
         group_type_id: type_id
       ) do
    Group
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, parent_id: parent_id, organization_id: org_id, group_type_id: type_id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp allow_nesting!(actor, parent_type_id: parent_type_id, child_type_id: child_type_id) do
    GroupTypeNesting
    |> Ash.Changeset.for_create(
      :create,
      %{parent_type_id: parent_type_id, child_type_id: child_type_id},
      actor: actor
    )
    |> Ash.create!()
  end

  describe "find/2 (existing subtree walk)" do
    test "finds a matching descendant at any depth under the given root" do
      actor = admin_actor()
      org = create_organization!(actor)
      network_type = create_group_type!(actor, "Red", organization_id: org.id)
      mentorship_type = create_group_type!(actor, "Mentoría", organization_id: org.id)
      allow_nesting!(actor, parent_type_id: network_type.id, child_type_id: network_type.id)
      allow_nesting!(actor, parent_type_id: network_type.id, child_type_id: mentorship_type.id)

      network =
        create_group!(actor, "Red Norte",
          parent_id: nil,
          organization_id: org.id,
          group_type_id: network_type.id
        )

      zone =
        create_group!(actor, "Zona 1",
          parent_id: network.id,
          organization_id: org.id,
          group_type_id: network_type.id
        )

      mentorship =
        create_group!(actor, "Mentoría de Juan",
          parent_id: zone.id,
          organization_id: org.id,
          group_type_id: mentorship_type.id
        )

      found = DescendantGroupsByType.find(network.id, mentorship_type.id)

      assert [%Group{id: id}] = found
      assert id == mentorship.id
    end

    test "does not see groups outside the given root's subtree" do
      actor = admin_actor()
      org = create_organization!(actor)
      network_type = create_group_type!(actor, "Red", organization_id: org.id)
      mentorship_type = create_group_type!(actor, "Mentoría", organization_id: org.id)
      allow_nesting!(actor, parent_type_id: network_type.id, child_type_id: mentorship_type.id)

      network_a =
        create_group!(actor, "Red A",
          parent_id: nil,
          organization_id: org.id,
          group_type_id: network_type.id
        )

      network_b =
        create_group!(actor, "Red B",
          parent_id: nil,
          organization_id: org.id,
          group_type_id: network_type.id
        )

      _mentorship_in_b =
        create_group!(actor, "Mentoría en B",
          parent_id: network_b.id,
          organization_id: org.id,
          group_type_id: mentorship_type.id
        )

      assert DescendantGroupsByType.find(network_a.id, mentorship_type.id) == []
    end
  end

  describe "find_in_organization/2" do
    test "finds matching groups across every root-level subtree in the organization" do
      actor = admin_actor()
      org = create_organization!(actor)
      network_type = create_group_type!(actor, "Red", organization_id: org.id)
      mentorship_type = create_group_type!(actor, "Mentoría", organization_id: org.id)
      allow_nesting!(actor, parent_type_id: network_type.id, child_type_id: mentorship_type.id)

      network_a =
        create_group!(actor, "Red A",
          parent_id: nil,
          organization_id: org.id,
          group_type_id: network_type.id
        )

      network_b =
        create_group!(actor, "Red B",
          parent_id: nil,
          organization_id: org.id,
          group_type_id: network_type.id
        )

      mentorship_a =
        create_group!(actor, "Mentoría en A",
          parent_id: network_a.id,
          organization_id: org.id,
          group_type_id: mentorship_type.id
        )

      mentorship_b =
        create_group!(actor, "Mentoría en B",
          parent_id: network_b.id,
          organization_id: org.id,
          group_type_id: mentorship_type.id
        )

      found = DescendantGroupsByType.find_in_organization(org.id, mentorship_type.id)

      assert MapSet.new(found, & &1.id) == MapSet.new([mentorship_a.id, mentorship_b.id])
    end

    test "includes a root-level group itself when its type matches" do
      actor = admin_actor()
      org = create_organization!(actor)
      mentorship_type = create_group_type!(actor, "Mentoría", organization_id: org.id)

      root_mentorship =
        create_group!(actor, "Mentoría raíz",
          parent_id: nil,
          organization_id: org.id,
          group_type_id: mentorship_type.id
        )

      found = DescendantGroupsByType.find_in_organization(org.id, mentorship_type.id)

      assert [%Group{id: id}] = found
      assert id == root_mentorship.id
    end

    test "does not see groups belonging to a different organization" do
      actor = admin_actor()
      org_a = create_organization!(actor)
      org_b = create_organization!(actor)
      mentorship_type_b = create_group_type!(actor, "Mentoría", organization_id: org_b.id)

      create_group!(actor, "Mentoría en B",
        parent_id: nil,
        organization_id: org_b.id,
        group_type_id: mentorship_type_b.id
      )

      assert DescendantGroupsByType.find_in_organization(org_a.id, mentorship_type_b.id) == []
    end

    test "returns an empty list when the organization has no matching groups" do
      actor = admin_actor()
      org = create_organization!(actor)
      network_type = create_group_type!(actor, "Red", organization_id: org.id)
      mentorship_type = create_group_type!(actor, "Mentoría", organization_id: org.id)

      create_group!(actor, "Red Norte",
        parent_id: nil,
        organization_id: org.id,
        group_type_id: network_type.id
      )

      assert DescendantGroupsByType.find_in_organization(org.id, mentorship_type.id) == []
    end
  end
end
