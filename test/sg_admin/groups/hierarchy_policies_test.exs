defmodule SgAdmin.Groups.HierarchyPoliciesTest do
  @moduledoc """
  Confirms the cascading hierarchy policies: a leader of any `Group` can
  manage everything nested under it (arbitrary depth), with no leaks across
  sibling branches — and that this holds for a standalone top-level group
  with no parent at all, not just for a fixed network > zone > small_group
  chain. This is the highest-risk area per PLAN.md's testing strategy.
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

  defp create_group!(admin, opts) do
    org = Keyword.get_lazy(opts, :organization_id, fn -> create_organization!(admin).id end)

    attrs =
      %{
        name: Keyword.get(opts, :name, "Grupo"),
        organization_id: org,
        parent_id: Keyword.get(opts, :parent_id)
      }

    Group
    |> Ash.Changeset.for_create(:create, attrs, actor: admin)
    |> Ash.create!()
  end

  defp create_network!(admin, name \\ "Red Norte") do
    create_group!(admin, type: :network, name: name)
  end

  defp create_zone!(admin, network, name \\ "Zona 1") do
    create_group!(admin,
      type: :zone,
      name: name,
      parent_id: network.id,
      organization_id: network.organization_id
    )
  end

  defp create_small_group!(admin, zone, name \\ "Grupo A") do
    create_group!(admin,
      type: :small_group,
      name: name,
      parent_id: zone.id,
      organization_id: zone.organization_id
    )
  end

  defp assign_leader!(admin, group, profile, role \\ :leader) do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, profile_id: profile.id, role: role},
      actor: admin
    )
    |> Ash.create!()
  end

  defp create_membership!(admin, group, profile) do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, profile_id: profile.id},
      actor: admin
    )
    |> Ash.create!()
  end

  describe "network leader" do
    test "can update their network, and its zones, groups, and members" do
      admin = admin_actor()
      {leader_user, leader_profile} = actor_with_profile!("Encargado Red")
      network = create_network!(admin)
      assign_leader!(admin, network, leader_profile)
      zone = create_zone!(admin, network)
      group = create_small_group!(admin, zone)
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
      assign_leader!(admin, network, leader_profile)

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
      assign_leader!(admin, zone, leader_profile)
      group = create_small_group!(admin, zone)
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
      assign_leader!(admin, zone, leader_profile)

      sibling_zone = create_zone!(admin, network, "Zona 2")
      sibling_group = create_small_group!(admin, sibling_zone, "Grupo Vecino")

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
      group = create_small_group!(admin, zone)
      assign_leader!(admin, group, leader_profile)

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
                 %{group_id: group.id, profile_id: new_profile.id},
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
      group = create_small_group!(admin, zone)
      assign_leader!(admin, group, leader_profile)

      sibling_group = create_small_group!(admin, zone, "Grupo Vecino")

      assert {:error, %Ash.Error.Forbidden{}} =
               sibling_group
               |> Ash.Changeset.for_update(:update, %{name: "Hackeada"}, actor: leader_user)
               |> Ash.update()
    end
  end

  describe "standalone top-level group (e.g. a ministry with no parent)" do
    test "its leader can manage it but not an unrelated group" do
      admin = admin_actor()
      {leader_user, leader_profile} = actor_with_profile!("Lider Ministerio")
      ministry = create_group!(admin, type: :ministry, name: "Alabanza")
      assign_leader!(admin, ministry, leader_profile)

      {_member_user, member_profile} = actor_with_profile!("Juan")
      membership = create_membership!(admin, ministry, member_profile)

      unrelated = create_group!(admin, type: :ministry, name: "Intercesión")

      assert {:ok, _} =
               ministry
               |> Ash.Changeset.for_update(:update, %{name: "Alabanza y Adoración"},
                 actor: leader_user
               )
               |> Ash.update()

      assert {:ok, _} =
               membership
               |> Ash.Changeset.for_update(:update, %{active: false}, actor: leader_user)
               |> Ash.update()

      assert {:error, %Ash.Error.Forbidden{}} =
               unrelated
               |> Ash.Changeset.for_update(:update, %{name: "Hackeada"}, actor: leader_user)
               |> Ash.update()
    end
  end

  test "a regular actor with no leadership assignment cannot write anywhere" do
    admin = admin_actor()
    {plain_user, _profile} = actor_with_profile!("Sin Rol")
    network = create_network!(admin)
    zone = create_zone!(admin, network)
    group = create_small_group!(admin, zone)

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

  describe "leader whose membership is not active and approved" do
    setup do
      admin = admin_actor()
      {leader_user, leader_profile} = actor_with_profile!("Encargado")
      network = create_network!(admin)
      zone = create_zone!(admin, network)
      group = create_small_group!(admin, zone)
      membership = assign_leader!(admin, group, leader_profile)

      %{
        admin: admin,
        leader_user: leader_user,
        leader_profile: leader_profile,
        group: group,
        network: network,
        membership: membership
      }
    end

    defp rename(group, actor) do
      group
      |> Ash.Changeset.for_update(:update, %{name: "Renombrado"}, actor: actor)
      |> Ash.update()
    end

    test "an active leader can manage the group (control)", ctx do
      assert {:ok, _} = rename(ctx.group, ctx.leader_user)
    end

    test "loses access once the membership is deactivated", ctx do
      ctx.membership
      |> Ash.Changeset.for_update(:update, %{active: false}, actor: ctx.admin)
      |> Ash.update!()

      assert {:error, %Ash.Error.Forbidden{}} = rename(ctx.group, ctx.leader_user)
    end

    test "a pending leader suggestion does not grant access", ctx do
      Ash.Seed.update!(ctx.membership, %{approval_status: :pending})

      assert {:error, %Ash.Error.Forbidden{}} = rename(ctx.group, ctx.leader_user)
    end

    test "an inactive leader of an ancestor loses access to its descendants", ctx do
      {ancestor_user, ancestor_profile} = actor_with_profile!("Encargado Red")
      ancestor_membership = assign_leader!(ctx.admin, ctx.network, ancestor_profile)
      assert {:ok, _} = rename(ctx.group, ancestor_user)

      ancestor_membership
      |> Ash.Changeset.for_update(:update, %{active: false}, actor: ctx.admin)
      |> Ash.update!()

      assert {:error, %Ash.Error.Forbidden{}} = rename(ctx.group, ancestor_user)
    end

    test "is dropped from managed_group_ids, leaders and leaders_count", ctx do
      alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup

      assert ctx.group.id in ActorManagesMembershipGroup.managed_group_ids(ctx.leader_profile.id)

      ctx.membership
      |> Ash.Changeset.for_update(:update, %{active: false}, actor: ctx.admin)
      |> Ash.update!()

      refute ctx.group.id in ActorManagesMembershipGroup.managed_group_ids(ctx.leader_profile.id)

      group = Ash.load!(ctx.group, [:leaders, :leaders_count], authorize?: false)
      assert group.leaders == []
      assert group.leaders_count == 0
    end
  end
end
