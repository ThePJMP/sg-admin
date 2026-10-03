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
end
