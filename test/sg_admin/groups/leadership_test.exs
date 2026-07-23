defmodule SgAdmin.Groups.LeadershipTest do
  @moduledoc """
  Covers the leadership join resources (NetworkLeader, ZoneLeader, and
  Membership with role: :leader for activities): assigning leaders,
  loading them back through `leaders`, the unique profile/activity
  constraint, and the admin-only write policy shared across the Groups
  domain.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Activity, Membership, Network, NetworkLeader, Organization, Zone, ZoneLeader}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp regular_actor do
    Ash.Seed.seed!(User, %{email: "regular-#{System.unique_integer()}@example.com"})
  end

  defp profile!(name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})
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

  defp create_group!(actor, zone) do
    Activity
    |> Ash.Changeset.for_create(:create, %{name: "Grupo A", zone_id: zone.id}, actor: actor)
    |> Ash.create!()
  end

  test "assigns a leader to a network and loads it back via :leaders" do
    actor = admin_actor()
    network = create_network!(actor)
    leader = profile!("Encargado Red")

    NetworkLeader
    |> Ash.Changeset.for_create(
      :create,
      %{network_id: network.id, profile_id: leader.id},
      actor: actor
    )
    |> Ash.create!()

    loaded = Ash.load!(network, [:leaders], actor: actor)
    assert [%Profile{id: leader_id}] = loaded.leaders
    assert leader_id == leader.id
  end

  test "assigns a leader to a zone and loads it back via :leaders" do
    actor = admin_actor()
    network = create_network!(actor)
    zone = create_zone!(actor, network)
    leader = profile!("Encargado Zona")

    ZoneLeader
    |> Ash.Changeset.for_create(:create, %{zone_id: zone.id, profile_id: leader.id}, actor: actor)
    |> Ash.create!()

    loaded = Ash.load!(zone, [:leaders], actor: actor)
    assert [%Profile{id: leader_id}] = loaded.leaders
    assert leader_id == leader.id
  end

  test "assigns up to 2 leaders to a group and loads them back via :leaders" do
    actor = admin_actor()
    network = create_network!(actor)
    zone = create_zone!(actor, network)
    group = create_group!(actor, zone)
    leader1 = profile!("Lider 1")
    leader2 = profile!("Lider 2")

    for leader <- [leader1, leader2] do
      Membership
      |> Ash.Changeset.for_create(
        :create,
        %{activity_id: group.id, profile_id: leader.id, role: :leader},
        actor: actor
      )
      |> Ash.create!()
    end

    loaded = Ash.load!(group, [:leaders], actor: actor)
    leader_ids = Enum.map(loaded.leaders, & &1.id) |> Enum.sort()
    assert leader_ids == Enum.sort([leader1.id, leader2.id])
  end

  test "the same profile cannot be assigned twice to the same group" do
    actor = admin_actor()
    network = create_network!(actor)
    zone = create_zone!(actor, network)
    group = create_group!(actor, zone)
    leader = profile!("Lider Duplicado")

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{activity_id: group.id, profile_id: leader.id, role: :leader},
      actor: actor
    )
    |> Ash.create!()

    assert {:error, %Ash.Error.Invalid{}} =
             Membership
             |> Ash.Changeset.for_create(
               :create,
               %{activity_id: group.id, profile_id: leader.id, role: :leader},
               actor: actor
             )
             |> Ash.create()
  end

  test "a non-admin actor cannot assign a group leader" do
    actor = admin_actor()
    non_admin = regular_actor()
    network = create_network!(actor)
    zone = create_zone!(actor, network)
    group = create_group!(actor, zone)
    leader = profile!("Lider")

    assert {:error, %Ash.Error.Forbidden{}} =
             Membership
             |> Ash.Changeset.for_create(
               :create,
               %{activity_id: group.id, profile_id: leader.id, role: :leader},
               actor: non_admin
             )
             |> Ash.create()
  end
end
