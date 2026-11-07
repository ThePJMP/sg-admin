defmodule SgAdmin.Groups.GroupsTest do
  @moduledoc """
  Covers the self-referencing Group hierarchy with variable nesting depth,
  Membership's active default, and the admin-only write policy shared
  across the Groups domain resources.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, Membership, Organization}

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

  defp create_group!(actor, name, parent_id: parent_id, organization_id: org_id) do
    Group
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, parent_id: parent_id, organization_id: org_id},
      actor: actor
    )
    |> Ash.create!()
  end

  test "builds the full hierarchy and loads relationships both ways" do
    actor = admin_actor()
    org = create_organization!(actor)
    network = create_group!(actor, "Red Norte", parent_id: nil, organization_id: org.id)
    zone = create_group!(actor, "Zona 1", parent_id: network.id, organization_id: org.id)
    small_group = create_group!(actor, "Grupo A", parent_id: zone.id, organization_id: org.id)

    user = Ash.Seed.seed!(User, %{email: "member-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Juan Perez", user_id: user.id})

    membership =
      Membership
      |> Ash.Changeset.for_create(:create, %{profile_id: profile.id, group_id: small_group.id},
        actor: actor
      )
      |> Ash.create!()

    assert membership.active == true

    loaded_network = Ash.load!(network, [:children], actor: actor)
    assert [%Group{id: zone_id}] = loaded_network.children
    assert zone_id == zone.id

    loaded_small_group = Ash.load!(small_group, [:memberships], actor: actor)
    assert [%Membership{id: membership_id}] = loaded_small_group.memberships
    assert membership_id == membership.id
  end

  test "a group cannot be created without an organization" do
    actor = admin_actor()

    assert {:error, %Ash.Error.Invalid{}} =
             Group
             |> Ash.Changeset.for_create(:create, %{name: "Sin org"}, actor: actor)
             |> Ash.create()
  end

  test "a non-admin actor cannot create a group" do
    actor = regular_actor()
    admin = admin_actor()
    org = create_organization!(admin)

    assert {:error, %Ash.Error.Forbidden{}} =
             Group
             |> Ash.Changeset.for_create(
               :create,
               %{name: "Red no autorizada", organization_id: org.id},
               actor: actor
             )
             |> Ash.create()
  end

  test "any authenticated actor can read the catalog" do
    admin = admin_actor()
    org = create_organization!(admin)
    group = create_group!(admin, "Red Visible", parent_id: nil, organization_id: org.id)

    reader = regular_actor()

    assert {:ok, _} = Ash.get(Group, group.id, actor: reader)
  end

  test "an unauthenticated actor (nil) cannot write" do
    admin = admin_actor()
    org = create_organization!(admin)

    assert {:error, %Ash.Error.Forbidden{}} =
             Group
             |> Ash.Changeset.for_create(:create, %{name: "Sin actor", organization_id: org.id},
               actor: nil
             )
             |> Ash.create()
  end
end
