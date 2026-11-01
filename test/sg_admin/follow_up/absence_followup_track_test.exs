defmodule SgAdmin.FollowUp.AbsenceFollowupTrackTest do
  @moduledoc """
  La ruta marcada como «seguimiento de ausencias» es la que recibe los casos
  abiertos desde Alertas: a lo más una por organización.
  """
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.FollowUp

  test "marking a route clears the flag on the organization's other routes" do
    admin = admin_actor()
    group = create_group!(admin, "Grupo")
    %{track: a} = track!(admin, group.organization_id)
    %{track: b} = track!(admin, group.organization_id)

    FollowUp.set_absence_followup!(a, actor: admin)
    FollowUp.set_absence_followup!(b, actor: admin)

    flagged =
      FollowUp.list_follow_up_tracks!(actor: admin)
      |> Enum.filter(& &1.absence_followup?)
      |> Enum.map(& &1.id)

    assert flagged == [b.id]
  end

  test "only admins can flag a route" do
    admin = admin_actor()
    group = create_group!(admin, "Grupo")
    %{track: track} = track!(admin, group.organization_id)
    {leader, _} = leader_of!(admin, group)

    assert {:error, %Ash.Error.Forbidden{}} =
             FollowUp.set_absence_followup(track, actor: leader)
  end
end
