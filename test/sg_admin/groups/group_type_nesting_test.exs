defmodule SgAdmin.Groups.GroupTypeNestingTest do
  @moduledoc """
  Covers admin-only CRUD on `GroupTypeNesting`, including a type allowing
  itself as a child (self-nesting), and rule uniqueness.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{GroupType, GroupTypeNesting, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp regular_actor do
    Ash.Seed.seed!(User, %{email: "regular-#{System.unique_integer()}@example.com"})
  end

  defp create_organization!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
    |> Ash.create!()
  end

  defp create_group_type!(actor, name, org_id) do
    GroupType
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org_id}, actor: actor)
    |> Ash.create!()
  end

  defp create_nesting!(actor, parent_type_id, child_type_id) do
    GroupTypeNesting
    |> Ash.Changeset.for_create(
      :create,
      %{parent_type_id: parent_type_id, child_type_id: child_type_id},
      actor: actor
    )
    |> Ash.create!()
  end

  test "an admin can create and destroy a nesting rule between two types" do
    admin = admin_actor()
    org = create_organization!(admin)
    network = create_group_type!(admin, "Red", org.id)
    zone = create_group_type!(admin, "Zona", org.id)

    rule = create_nesting!(admin, network.id, zone.id)
    assert rule.parent_type_id == network.id
    assert rule.child_type_id == zone.id

    assert :ok = Ash.destroy(rule, actor: admin)
  end

  test "a type can allow itself as a child (self-nesting)" do
    admin = admin_actor()
    org = create_organization!(admin)
    zone = create_group_type!(admin, "Zona", org.id)

    rule = create_nesting!(admin, zone.id, zone.id)
    assert rule.parent_type_id == zone.id
    assert rule.child_type_id == zone.id
  end

  test "a non-admin actor can read but not create/destroy a nesting rule" do
    admin = admin_actor()
    reader = regular_actor()
    org = create_organization!(admin)
    network = create_group_type!(admin, "Red", org.id)
    zone = create_group_type!(admin, "Zona", org.id)
    rule = create_nesting!(admin, network.id, zone.id)

    assert {:ok, _} = Ash.get(GroupTypeNesting, rule.id, actor: reader)

    assert {:error, %Ash.Error.Forbidden{}} =
             GroupTypeNesting
             |> Ash.Changeset.for_create(
               :create,
               %{parent_type_id: zone.id, child_type_id: network.id},
               actor: reader
             )
             |> Ash.create()

    assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(rule, actor: reader)
  end

  test "the same nesting rule cannot be created twice" do
    admin = admin_actor()
    org = create_organization!(admin)
    network = create_group_type!(admin, "Red", org.id)
    zone = create_group_type!(admin, "Zona", org.id)
    create_nesting!(admin, network.id, zone.id)

    assert {:error, %Ash.Error.Invalid{}} =
             GroupTypeNesting
             |> Ash.Changeset.for_create(
               :create,
               %{parent_type_id: network.id, child_type_id: zone.id},
               actor: admin
             )
             |> Ash.create()
  end
end
