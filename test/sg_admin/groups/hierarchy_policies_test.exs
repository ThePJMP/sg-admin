defmodule SgAdmin.Groups.HierarchyPoliciesTest do
  @moduledoc """
  Confirms the cascading hierarchy policies: a network leader can manage
  everything under their network, a zone leader everything under their
  zone, and a group leader only their own group — with no leaks across
  sibling branches. This is the highest-risk area per PLAN.md's testing
  strategy.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Activity, Membership, Network, NetworkLeader, Organization, Zone, ZoneLeader}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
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

  defp create_network!(admin, name \\ "Red Norte") do
    org = create_organization!(admin)
    Network
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org.id}, actor: admin)
    |> Ash.create!()
  end

  defp create_zone!(admin, network, name \\ "Zona 1") do
    Zone
    |> Ash.Changeset.for_create(:create, %{name: name, network_id: network.id}, actor: admin)
    |> Ash.create!()
  end

  defp create_group!(admin, zone, name \\ "Grupo A") do
    Activity
    |> Ash.Changeset.for_create(:create, %{name: name, zone_id: zone.id}, actor: admin)
    |> Ash.create!()
  end

  defp assign_network_leader!(admin, network, profile) do
    NetworkLeader
    |> Ash.Changeset.for_create(
      :create,
      %{network_id: network.id, profile_id: profile.id},
      actor: admin
    )
    |> Ash.create!()
  end

  defp assign_zone_leader!(admin, zone, profile) do
    ZoneLeader
    |> Ash.Changeset.for_create(:create, %{zone_id: zone.id, profile_id: profile.id},
      actor: admin
    )
    |> Ash.create!()
  end

  defp assign_group_leader!(admin, group, profile) do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{activity_id: group.id, profile_id: profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()
  end

  defp create_membership!(admin, group, profile) do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{activity_id: group.id, profile_id: profile.id},
      actor: admin
    )
    |> Ash.create!()
  end

  describe "network leader" do
    test "can update their network, and its zones, groups, and members" do
      admin = admin_actor()
      {leader_user, leader_profile} = actor_with_profile!("Encargado Red")
      network = create_network!(admin)
      assign_network_leader!(admin, network, leader_profile)
      zone = create_zone!(admin, network)
      group = create_group!(admin, zone)
      {_member_user, member_profile} = actor_with_profile!("Juan")
      membership = create_membership!(admin, group, member_profile)

      assert {:ok, _} =
               network
               |> Ash.Changeset.for_update(:update, %{name: "Red Actualizada"},
                 actor: leader_user
               )
               |> Ash.update()

      assert {:ok, _} =
               zone
               |> Ash.Changeset.for_update(:update, %{name: "Zona Actualizada"},
                 actor: leader_user
               )
               |> Ash.update()

      assert {:ok, _} =
               group
               |> Ash.Changeset.for_update(:update, %{name: "Grupo Actualizado"},
                 actor: leader_user
               )
               |> Ash.update()

      assert {:ok, _} =
               membership
               |> Ash.Changeset.for_update(:update, %{active: false}, actor: leader_user)
               |> Ash.update()
    end

    test "cannot update a different network or its zones" do
      admin = admin_actor()
      {leader_user, leader_profile} = actor_with_profile!("Encargado Red")
      network = create_network!(admin)
      assign_network_leader!(admin, network, leader_profile)

      other_network = create_network!(admin, "Red Sur")
      other_zone = create_zone!(admin, other_network)

      assert {:error, %Ash.Error.Forbidden{}} =
               other_network
               |> Ash.Changeset.for_update(:update, %{name: "Hackeada"}, actor: leader_user)
               |> Ash.update()

      assert {:error, %Ash.Error.Forbidden{}} =
               other_zone
               |> Ash.Changeset.for_update(:update, %{name: "Hackeada"}, actor: leader_user)
               |> Ash.update()
    end
  end

  describe "zone leader" do
    test "can update their zone, and its groups and members, but not the network" do
      admin = admin_actor()
      {leader_user, leader_profile} = actor_with_profile!("Encargado Zona")
      network = create_network!(admin)
      zone = create_zone!(admin, network)
      assign_zone_leader!(admin, zone, leader_profile)
      group = create_group!(admin, zone)
      {_member_user, member_profile} = actor_with_profile!("Juan")
      membership = create_membership!(admin, group, member_profile)

      assert {:ok, _} =
               zone
               |> Ash.Changeset.for_update(:update, %{name: "Zona Actualizada"},
                 actor: leader_user
               )
               |> Ash.update()

      assert {:ok, _} =
               group
               |> Ash.Changeset.for_update(:update, %{name: "Grupo Actualizado"},
                 actor: leader_user
               )
               |> Ash.update()

      assert {:ok, _} =
               membership
               |> Ash.Changeset.for_update(:update, %{active: false}, actor: leader_user)
               |> Ash.update()

      assert {:error, %Ash.Error.Forbidden{}} =
               network
               |> Ash.Changeset.for_update(:update, %{name: "Hackeada"}, actor: leader_user)
               |> Ash.update()
    end

    test "cannot update a sibling zone or its groups in the same network" do
      admin = admin_actor()
      {leader_user, leader_profile} = actor_with_profile!("Encargado Zona")
      network = create_network!(admin)
      zone = create_zone!(admin, network)
      assign_zone_leader!(admin, zone, leader_profile)

      sibling_zone = create_zone!(admin, network, "Zona 2")
      sibling_group = create_group!(admin, sibling_zone, "Grupo Vecino")

      assert {:error, %Ash.Error.Forbidden{}} =
               sibling_zone
               |> Ash.Changeset.for_update(:update, %{name: "Hackeada"}, actor: leader_user)
               |> Ash.update()

      assert {:error, %Ash.Error.Forbidden{}} =
               sibling_group
               |> Ash.Changeset.for_update(:update, %{name: "Hackeada"}, actor: leader_user)
               |> Ash.update()
    end
  end

  describe "group leader" do
    test "can update their group and its members, but not the zone or network" do
      admin = admin_actor()
      {leader_user, leader_profile} = actor_with_profile!("Lider Grupo")
      network = create_network!(admin)
      zone = create_zone!(admin, network)
      group = create_group!(admin, zone)
      assign_group_leader!(admin, group, leader_profile)

      {_member_user, member_profile} = actor_with_profile!("Juan")
      membership = create_membership!(admin, group, member_profile)

      assert {:ok, _} =
               group
               |> Ash.Changeset.for_update(:update, %{name: "Grupo Actualizado"},
                 actor: leader_user
               )
               |> Ash.update()

      assert {:ok, _} =
               membership
               |> Ash.Changeset.for_update(:update, %{active: false}, actor: leader_user)
               |> Ash.update()

      {_new_user, new_profile} = actor_with_profile!("Nuevo Miembro")

      assert {:ok, _} =
               Membership
               |> Ash.Changeset.for_create(
                 :create,
                 %{activity_id: group.id, profile_id: new_profile.id},
                 actor: leader_user
               )
               |> Ash.create()

      assert {:error, %Ash.Error.Forbidden{}} =
               zone
               |> Ash.Changeset.for_update(:update, %{name: "Hackeada"}, actor: leader_user)
               |> Ash.update()

      assert {:error, %Ash.Error.Forbidden{}} =
               network
               |> Ash.Changeset.for_update(:update, %{name: "Hackeada"}, actor: leader_user)
               |> Ash.update()
    end

    test "cannot update a sibling group in the same zone" do
      admin = admin_actor()
      {leader_user, leader_profile} = actor_with_profile!("Lider Grupo")
      network = create_network!(admin)
      zone = create_zone!(admin, network)
      group = create_group!(admin, zone)
      assign_group_leader!(admin, group, leader_profile)

      sibling_group = create_group!(admin, zone, "Grupo Vecino")

      assert {:error, %Ash.Error.Forbidden{}} =
               sibling_group
               |> Ash.Changeset.for_update(:update, %{name: "Hackeada"}, actor: leader_user)
               |> Ash.update()
    end
  end

  test "a regular actor with no leadership assignment cannot write anywhere" do
    admin = admin_actor()
    {plain_user, _profile} = actor_with_profile!("Sin Rol")
    network = create_network!(admin)
    zone = create_zone!(admin, network)
    group = create_group!(admin, zone)

    assert {:error, %Ash.Error.Forbidden{}} =
             network
             |> Ash.Changeset.for_update(:update, %{name: "Hackeada"}, actor: plain_user)
             |> Ash.update()

    assert {:error, %Ash.Error.Forbidden{}} =
             zone
             |> Ash.Changeset.for_update(:update, %{name: "Hackeada"}, actor: plain_user)
             |> Ash.update()

    assert {:error, %Ash.Error.Forbidden{}} =
             group
             |> Ash.Changeset.for_update(:update, %{name: "Hackeada"}, actor: plain_user)
             |> Ash.update()
  end
end
