defmodule SgAdmin.Groups.ConsolidationStageTest do
  @moduledoc """
  Etapas de una ruta de seguimiento (`design_handoff_asistencia` ETAPA_9.md
  §3, ETAPA_10.md §3): admin-only, se agregan al final del embudo **de su
  ruta** y el nombre es único por ruta, no por organización.
  """
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.FollowUp

  test "new stages go to the end of their track's funnel" do
    admin = admin_actor()
    group = create_group!(admin, "Grupo")
    %{track: track} = track!(admin, group.organization_id, stages: [])

    first =
      FollowUp.create_consolidation_stage!(%{name: "Primera", track_id: track.id}, actor: admin)

    second =
      FollowUp.create_consolidation_stage!(%{name: "Segunda", track_id: track.id}, actor: admin)

    assert {first.position, second.position} == {0, 1}

    assert ["Primera", "Segunda"] =
             FollowUp.list_track_stages!(track.id, actor: admin) |> Enum.map(& &1.name)
  end

  test "positions and names are scoped to the track" do
    admin = admin_actor()
    group = create_group!(admin, "Grupo")
    %{track: a} = track!(admin, group.organization_id, stages: ["Visita"])
    %{track: b} = track!(admin, group.organization_id, stages: [])

    other = FollowUp.create_consolidation_stage!(%{name: "Visita", track_id: b.id}, actor: admin)

    assert other.position == 0
    assert [%{name: "Visita"}] = FollowUp.list_track_stages!(a.id, actor: admin)

    assert {:error, %Ash.Error.Invalid{}} =
             FollowUp.create_consolidation_stage(%{name: "Visita", track_id: a.id}, actor: admin)
  end

  test "only admins manage stages" do
    admin = admin_actor()
    group = create_group!(admin, "Grupo")
    %{track: track} = track!(admin, group.organization_id)
    {leader, _} = leader_of!(admin, group)

    assert {:error, %Ash.Error.Forbidden{}} =
             FollowUp.create_consolidation_stage(%{name: "Etapa", track_id: track.id},
               actor: leader
             )
  end

  describe "kind" do
    alias SgAdmin.Accounts.Profile

    defp set_kind(stage, kind, admin),
      do: FollowUp.set_consolidation_stage_kind(stage, %{kind: kind}, actor: admin)

    test "the first stage of a track is its initial one, the rest are active" do
      admin = admin_actor()
      group = create_group!(admin, "Grupo")
      %{stages: [first, second]} = track!(admin, group.organization_id)

      assert {first.kind, second.kind} == {:initial, :active}
    end

    test "marking another stage as initial demotes the previous one" do
      admin = admin_actor()
      group = create_group!(admin, "Grupo")
      %{track: track, stages: [first, second]} = track!(admin, group.organization_id)

      assert {:ok, %{kind: :initial}} = set_kind(second, :initial, admin)

      kinds = FollowUp.list_track_stages!(track.id, actor: admin) |> Map.new(&{&1.id, &1.kind})
      assert %{first.id => :active, second.id => :initial} == kinds
    end

    test "the initial stage cannot be switched away or archived without a replacement" do
      admin = admin_actor()
      group = create_group!(admin, "Grupo")
      %{stages: [first, _second]} = track!(admin, group.organization_id)

      assert {:error, %Ash.Error.Invalid{}} = set_kind(first, :lost, admin)

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.destroy_consolidation_stage(first, actor: admin)
    end

    test "exit stages can be marked done or lost" do
      admin = admin_actor()
      group = create_group!(admin, "Grupo")
      %{stages: [_first, second]} = track!(admin, group.organization_id)

      assert {:ok, %{kind: :done}} = set_kind(second, :done, admin)
      assert {:ok, %{kind: :lost}} = set_kind(second, :lost, admin)
    end

    test "a new case lands in the initial stage even after the funnel is reordered" do
      admin = admin_actor()
      group = create_group!(admin, "Grupo")
      %{track: track, stages: [first, second]} = track!(admin, group.organization_id)

      # `second` becomes the entry point and moves to the top of the funnel.
      {:ok, _} = set_kind(second, :initial, admin)
      FollowUp.update_consolidation_stage!(second, %{position: -1}, actor: admin)

      person = Ash.Seed.seed!(Profile, %{name: "Ana"})
      follow_up = open_case!(admin, track, person)

      assert follow_up.stage_id == second.id
      refute follow_up.stage_id == first.id
    end
  end
end
