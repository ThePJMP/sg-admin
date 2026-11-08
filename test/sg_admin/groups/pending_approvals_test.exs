defmodule SgAdmin.Groups.PendingApprovalsTest do
  @moduledoc "Member suggestions waiting for an answer: only for a strict ancestor leader or an admin."
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.Groups.{Group, Membership, PendingApprovals}

  defp setup! do
    admin = admin_actor()
    org = create_organization!(admin)
    zone = create_group!(admin, "Zona", org.id)
    cell = Ash.Seed.seed!(Group, %{name: "Celula", organization_id: org.id, parent_id: zone.id})
    {boss, _} = leader_of!(admin, zone, "Supervisor")
    {cell_leader, _} = leader_of!(admin, cell, "Lider Celula")

    suggest = fn name, days_ago ->
      profile = Ash.Seed.seed!(Profile, %{name: name})

      Ash.Seed.seed!(Membership, %{
        profile_id: profile.id,
        group_id: cell.id,
        role: :member,
        approval_status: :pending,
        inserted_at: DateTime.add(DateTime.utc_now(), -days_ago * 86_400, :second)
      })
    end

    %{admin: admin, boss: boss, cell_leader: cell_leader, suggest: suggest}
  end

  defp for_actor(actor), do: PendingApprovals.for_actor(actor, SgAdmin.LocalDate.today())

  test "the ancestor leader sees the pending suggestions, oldest first, with days waiting" do
    ctx = setup!()
    ctx.suggest.("Reciente", 1)
    ctx.suggest.("Antigua", 9)

    assert [
             %{membership: %{profile: %{name: "Antigua"}}, days: 9},
             %{membership: %{profile: %{name: "Reciente"}}, days: 1}
           ] = for_actor(ctx.boss)
  end

  test "the group's own leader can't answer their own suggestion, so it isn't listed for them" do
    ctx = setup!()
    ctx.suggest.("Ana", 2)

    assert for_actor(ctx.cell_leader) == []
  end

  test "an admin sees every pending suggestion, and approved ones never show" do
    ctx = setup!()
    ctx.suggest.("Ana", 2)

    approved = Ash.Seed.seed!(Profile, %{name: "Ya aprobado"})
    [cell] = Ash.read!(Group, authorize?: false) |> Enum.filter(&(&1.name == "Celula"))
    Ash.Seed.seed!(Membership, %{profile_id: approved.id, group_id: cell.id, role: :member})

    assert [%{membership: %{profile: %{name: "Ana"}}}] = for_actor(ctx.admin)
  end
end
