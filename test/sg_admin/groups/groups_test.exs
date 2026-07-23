defmodule SgAdmin.Groups.GroupsTest do
  @moduledoc """
  Covers the Network > Zone > Activity > Membership hierarchy: required
  relationships, Membership's active default, and the admin-only write
  policy shared across the Groups domain resources.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Activity, Membership, Network, Organization, Zone}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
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

  defp create_network!(actor) do
    org = create_organization!(actor)
    Network
    |> Ash.Changeset.for_create(:create, %{name: "Red Norte", organization_id: org.id}, actor: actor)
    |> Ash.create!()
  end

  defp create_zone!(actor, network) do
    Zone
    |> Ash.Changeset.for_create(:create, %{name: "Zona 1", network_id: network.id}, actor: actor)
    |> Ash.create!()
  end

  defp create_activity!(actor, zone) do
    Activity
    |> Ash.Changeset.for_create(:create, %{name: "Grupo A", zone_id: zone.id}, actor: actor)
    |> Ash.create!()
  end

  test "builds the full hierarchy and loads relationships both ways" do
    actor = admin_actor()
    network = create_network!(actor)
    zone = create_zone!(actor, network)
    activity = create_activity!(actor, zone)

    user = Ash.Seed.seed!(User, %{email: "member-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Juan Perez", user_id: user.id})

    membership =
      Membership
      |> Ash.Changeset.for_create(:create, %{profile_id: profile.id, activity_id: activity.id},
        actor: actor
      )
      |> Ash.create!()

    assert membership.active == true

    loaded_network = Ash.load!(network, [:zones], actor: actor)
    assert [%Zone{id: zone_id}] = loaded_network.zones
    assert zone_id == zone.id

    loaded_activity = Ash.load!(activity, [:memberships], actor: actor)
    assert [%Membership{id: membership_id}] = loaded_activity.memberships
    assert membership_id == membership.id
  end

  test "an activity cannot be created without a zone" do
    actor = admin_actor()

    assert {:error, %Ash.Error.Invalid{}} =
             Activity
             |> Ash.Changeset.for_create(:create, %{name: "Sin zona"}, actor: actor)
             |> Ash.create()
  end

  test "a zone cannot be created without a network" do
    actor = admin_actor()

    assert {:error, %Ash.Error.Invalid{}} =
             Zone
             |> Ash.Changeset.for_create(:create, %{name: "Sin red"}, actor: actor)
             |> Ash.create()
  end

  test "a non-admin actor cannot create a network" do
    actor = regular_actor()
    admin = admin_actor()
    org = create_organization!(admin)

    assert {:error, %Ash.Error.Forbidden{}} =
             Network
             |> Ash.Changeset.for_create(:create, %{name: "Red no autorizada", organization_id: org.id}, actor: actor)
             |> Ash.create()
  end

  test "any authenticated actor can read the catalog" do
    admin = admin_actor()
    network = create_network!(admin)

    reader = regular_actor()

    assert {:ok, _} = Ash.get(Network, network.id, actor: reader)
  end

  test "an unauthenticated actor (nil) cannot write" do
    admin = admin_actor()
    org = create_organization!(admin)

    assert {:error, %Ash.Error.Forbidden{}} =
             Network
             |> Ash.Changeset.for_create(:create, %{name: "Sin actor", organization_id: org.id}, actor: nil)
             |> Ash.create()
  end
end
