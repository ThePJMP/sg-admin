defmodule SgAdmin.Groups.ConsolidationStageTest do
  @moduledoc """
  Embudo de consolidación (`design_handoff_asistencia` ETAPA_9.md §3/9a):
  etapas admin-only que se agregan al final, y `Profile.set_consolidation_stage`
  gated por quien gestiona a la persona, con `Activity{kind: :stage_change}`
  autogenerada solo cuando la etapa cambia de verdad.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.{Accounts, Groups}
  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Activity, Group, Membership, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp create_group!(actor, name) do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
      |> Ash.create!()

    Group
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org.id}, actor: actor)
    |> Ash.create!()
  end

  defp add_member!(actor, group, profile, role \\ :member) do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: profile.id, group_id: group.id, role: role},
      actor: actor
    )
    |> Ash.create!()
  end

  defp leader_of!(admin, group) do
    user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Lider", user_id: user.id})
    add_member!(admin, group, profile, :leader)
    user
  end

  defp stage!(admin, group, name) do
    Groups.create_consolidation_stage!(%{name: name, organization_id: group.organization_id},
      actor: admin
    )
  end

  test "new stages go to the end of the funnel" do
    admin = admin_actor()
    group = create_group!(admin, "Grupo")

    first = stage!(admin, group, "Primera visita")
    second = stage!(admin, group, "Segunda visita")

    assert first.position == 0
    assert second.position == 1

    assert ["Primera visita", "Segunda visita"] =
             Groups.list_consolidation_stages!(actor: admin) |> Enum.map(& &1.name)
  end

  test "only admins manage stages" do
    admin = admin_actor()
    group = create_group!(admin, "Grupo")
    leader = leader_of!(admin, group)

    assert {:error, %Ash.Error.Forbidden{}} =
             Groups.create_consolidation_stage(
               %{name: "Etapa", organization_id: group.organization_id},
               actor: leader
             )
  end

  test "a leader moves someone they manage and the move lands in the timeline" do
    admin = admin_actor()
    group = create_group!(admin, "Grupo")
    leader = leader_of!(admin, group)
    profile = Ash.Seed.seed!(Profile, %{name: "Visita"})
    add_member!(admin, group, profile)
    stage = stage!(admin, group, "Primera visita")

    {:ok, moved} =
      Accounts.set_consolidation_stage(profile, %{consolidation_stage_id: stage.id},
        actor: leader
      )

    assert moved.consolidation_stage_id == stage.id

    assert [%{body: "Consolidación: fuera del embudo → Primera visita"}] =
             Activity
             |> Ash.Query.filter(profile_id == ^profile.id and kind == :stage_change)
             |> Ash.read!(authorize?: false)

    # Same stage again: no new timeline row.
    {:ok, _} =
      Accounts.set_consolidation_stage(moved, %{consolidation_stage_id: stage.id}, actor: leader)

    assert 1 ==
             Activity
             |> Ash.Query.filter(profile_id == ^profile.id and kind == :stage_change)
             |> Ash.count!(authorize?: false)
  end

  test "a leader cannot move someone outside their network" do
    admin = admin_actor()
    group = create_group!(admin, "Grupo")
    other = create_group!(admin, "Otro")
    leader = leader_of!(admin, group)
    profile = Ash.Seed.seed!(Profile, %{name: "Ajena"})
    add_member!(admin, other, profile)
    stage = stage!(admin, group, "Primera visita")

    assert {:error, %Ash.Error.Forbidden{}} =
             Accounts.set_consolidation_stage(profile, %{consolidation_stage_id: stage.id},
               actor: leader
             )
  end
end
