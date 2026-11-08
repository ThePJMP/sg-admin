defmodule SgAdmin.FollowUp.LeaderHealthTest do
  @moduledoc """
  What a supervisor sees of each leader: load against recent actions, so a leader
  with nothing waiting is not read as inactive.
  """
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.FollowUp.{Activity, LeaderHealth}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.Group

  test "state/2 tells inactive apart from nothing to do" do
    assert LeaderHealth.state(3, 0) == :stalled
    assert LeaderHealth.state(3, 2) == :busy
    assert LeaderHealth.state(0, 2) == :on_track
    assert LeaderHealth.state(0, 0) == :no_load
  end

  defp overdue_task!(leader_profile, member) do
    Ash.Seed.seed!(Activity, %{
      kind: :task,
      status: :pending,
      body: "Llamar",
      profile_id: member.id,
      assigned_to_id: leader_profile.id,
      due_on: Date.add(SgAdmin.LocalDate.today(), -3)
    })
  end

  defp note_by!(leader_profile, member, days_ago) do
    Ash.Seed.seed!(Activity, %{
      kind: :note,
      body: "Visita",
      profile_id: member.id,
      created_by_id: leader_profile.id,
      occurred_on: Date.add(SgAdmin.LocalDate.today(), -days_ago)
    })
  end

  defp setup! do
    admin = admin_actor()
    org = create_organization!(admin)
    north = create_group!(admin, "Norte", org.id)
    {boss, boss_profile} = leader_of!(admin, north, "Boss")

    leader = fn name ->
      group = Ash.Seed.seed!(Group, %{name: name, organization_id: org.id, parent_id: north.id})
      {_user, profile} = leader_of!(admin, group, "Lider #{name}")
      member = Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Miembro #{name}"})
      add_member!(admin, group, member)
      {profile, member}
    end

    scope =
      Groups.list_groups_led_by!(actor: boss, query: [filter: [leaders: [id: boss_profile.id]]])

    %{boss: boss, scope: scope, leader: leader}
  end

  defp health(ctx), do: LeaderHealth.for_scope(ctx.scope, ctx.boss, SgAdmin.LocalDate.today())

  test "a leader with overdue work and no actions is stalled; with actions, busy" do
    ctx = setup!()
    {stalled, stalled_member} = ctx.leader.("A")
    {busy, busy_member} = ctx.leader.("B")
    overdue_task!(stalled, stalled_member)
    overdue_task!(busy, busy_member)
    note_by!(busy, busy_member, 1)
    # An action older than the window doesn't count as recent.
    note_by!(stalled, stalled_member, 20)

    by_name = Map.new(health(ctx), &{&1.profile.name, &1})

    assert %{state: :stalled, overdue_tasks: 1, load: 1, actions_14d: 0, actions_prev_14d: 1} =
             by_name["Lider A"]

    assert %{state: :busy, actions_14d: 1, last_action_on: last} = by_name["Lider B"]
    assert last == Date.add(SgAdmin.LocalDate.today(), -1)
  end

  test "a leader with nothing waiting is «no_load», never stalled, and the list is most urgent first" do
    ctx = setup!()
    {idle, _} = ctx.leader.("A")
    {stalled, member} = ctx.leader.("B")
    overdue_task!(stalled, member)

    assert [%{state: :stalled}, %{state: :no_load} = quiet] = health(ctx)
    assert quiet.profile.id == idle.id
    assert quiet.load == 0
  end

  test "the supervisor is left out and someone leading nothing gets an empty list" do
    ctx = setup!()
    assert health(ctx) == []
    assert LeaderHealth.for_scope([], ctx.boss, SgAdmin.LocalDate.today()) == []
  end
end
