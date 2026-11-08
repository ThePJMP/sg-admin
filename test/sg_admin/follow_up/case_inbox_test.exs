defmodule SgAdmin.FollowUp.CaseInboxTest do
  @moduledoc """
  What each person owes across routes (`CaseInbox`): a coordinator sees the
  route's unassigned and stale cases, the owner only their own stale ones,
  and a case parked in a done or lost stage counts for nobody.
  """
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.CaseInbox

  defp days_ago(days), do: DateTime.add(DateTime.utc_now(), -days * 86_400, :second)

  defp setup! do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    %{track: track, stages: [_initial, exit_stage]} = track!(admin, group.organization_id)
    FollowUp.update_follow_up_track!(track, %{aging_days: 5}, actor: admin)
    FollowUp.set_consolidation_stage_kind!(exit_stage, %{kind: :done}, actor: admin)

    {coordinator, coordinator_profile} = team_user!(admin, track, :coordinator, "Coordi")
    {leader, leader_profile} = leader_of!(admin, group)

    new_case = fn name, opened_days_ago, attrs ->
      person = Ash.Seed.seed!(Profile, %{name: name})
      add_member!(admin, group, person)
      open_case!(admin, track, person, Map.merge(%{opened_at: days_ago(opened_days_ago)}, attrs))
    end

    %{
      admin: admin,
      track: track,
      exit_stage: exit_stage,
      coordinator: coordinator,
      coordinator_profile: coordinator_profile,
      leader: leader,
      leader_profile: leader_profile,
      new_case: new_case
    }
  end

  test "a coordinator sees unassigned and stale cases of the route" do
    ctx = setup!()
    ctx.new_case.("Ana Nueva", 0, %{})
    ctx.new_case.("Beto Viejo", 10, %{})

    assert [%{track: track, unassigned: 2, aged: 1, closure_requested: 0, total: 3}] =
             CaseInbox.for_actor(ctx.coordinator, ctx.coordinator_profile)

    assert track.id == ctx.track.id
  end

  test "the owner only sees their own stale cases, not the route's unassigned ones" do
    ctx = setup!()
    ctx.new_case.("Carla Suya", 10, %{owner_id: ctx.leader_profile.id})
    ctx.new_case.("Dani Sin Dueño", 10, %{})

    assert [%{aged: 1, unassigned: 0, closure_requested: 0, total: 1}] =
             CaseInbox.for_actor(ctx.leader, ctx.leader_profile)
  end

  test "a case parked in a done stage counts for nobody" do
    ctx = setup!()
    parked = ctx.new_case.("Eva Resuelta", 30, %{})
    FollowUp.set_case_stage!(parked, %{stage_id: ctx.exit_stage.id}, actor: ctx.admin)

    assert [] = CaseInbox.for_actor(ctx.coordinator, ctx.coordinator_profile)
  end

  test "a closure proposed from a done stage still waits for the coordinator" do
    ctx = setup!()
    parked = ctx.new_case.("Gabi Propuesta", 0, %{owner_id: ctx.leader_profile.id})
    FollowUp.set_case_stage!(parked, %{stage_id: ctx.exit_stage.id}, actor: ctx.admin)
    {:ok, _} = FollowUp.propose_case_closure(parked, actor: ctx.leader)

    assert [%{closure_requested: 1, aged: 0, unassigned: 0, total: 1}] =
             CaseInbox.for_actor(ctx.coordinator, ctx.coordinator_profile)

    # …and once the coordinator closes it, it counts for nobody.
    assert [] = CaseInbox.for_actor(ctx.leader, ctx.leader_profile)
  end

  test "someone with nothing waiting gets an empty list" do
    ctx = setup!()
    ctx.new_case.("Fer Reciente", 0, %{owner_id: ctx.leader_profile.id})

    assert [] = CaseInbox.for_actor(ctx.leader, ctx.leader_profile)
  end
end
