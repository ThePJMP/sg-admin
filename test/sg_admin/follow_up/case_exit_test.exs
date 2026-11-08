defmodule SgAdmin.FollowUp.CaseExitTest do
  @moduledoc """
  Moving a case into a «Resuelto» / «Perdido» stage closes it through the normal
  flow: the coordinator closes (done: propose + approve, lost: by exception);
  anyone else only proposes a resolved case; and a refused closure leaves the
  case where it was.
  """
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.CaseExit

  defp setup! do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")

    %{track: track, stages: [pending, done, lost], reasons: [success, gone]} =
      track!(admin, group.organization_id, stages: ["Pendiente", "Resuelto", "Perdido"])

    FollowUp.set_consolidation_stage_kind!(done, %{kind: :done}, actor: admin)
    FollowUp.set_consolidation_stage_kind!(lost, %{kind: :lost}, actor: admin)

    {coordinator, _} = team_user!(admin, track, :coordinator, "Coordi")
    {leader, leader_profile} = leader_of!(admin, group)

    person = Ash.Seed.seed!(Profile, %{name: "Ana"})
    add_member!(admin, group, person)
    follow_up = open_case!(admin, track, person, %{owner_id: leader_profile.id})

    %{
      admin: admin,
      track: track,
      pending: pending,
      done: Map.put(done, :kind, :done),
      lost: Map.put(lost, :kind, :lost),
      success: success,
      gone: gone,
      coordinator: coordinator,
      leader: leader,
      follow_up: follow_up
    }
  end

  defp reload(ctx), do: Ash.get!(FollowUp.FollowUpCase, ctx.follow_up.id, authorize?: false)

  test "a coordinator moving to done closes the case with the chosen reason" do
    ctx = setup!()

    assert {:ok, _} =
             CaseExit.move(
               ctx.follow_up,
               ctx.done,
               %{closure_reason_id: ctx.success.id, closure_note: "Ya asiste"},
               ctx.coordinator
             )

    closed = reload(ctx)
    assert closed.status == :closed
    assert closed.stage_id == ctx.done.id
    assert closed.closure_reason_id == ctx.success.id
  end

  test "a coordinator moving to lost closes by exception, and the note is required" do
    ctx = setup!()

    assert {:error, _} =
             CaseExit.move(
               ctx.follow_up,
               ctx.lost,
               %{closure_reason_id: ctx.gone.id},
               ctx.coordinator
             )

    untouched = reload(ctx)
    assert {untouched.status, untouched.stage_id} == {:open, ctx.pending.id}

    assert {:ok, _} =
             CaseExit.move(
               ctx.follow_up,
               ctx.lost,
               %{closure_reason_id: ctx.gone.id, closure_note: "Se mudó de ciudad"},
               ctx.coordinator
             )

    assert %{status: :closed, stage_id: stage_id} = reload(ctx)
    assert stage_id == ctx.lost.id
  end

  test "the owner moving to done only proposes the closure" do
    ctx = setup!()

    assert {:ok, _} = CaseExit.move(ctx.follow_up, ctx.done, %{}, ctx.leader)

    assert %{status: :closure_requested, stage_id: stage_id} = reload(ctx)
    assert stage_id == ctx.done.id
  end

  test "the owner can't mark a case as lost" do
    ctx = setup!()

    assert {:error, _} = CaseExit.move(ctx.follow_up, ctx.lost, %{}, ctx.leader)

    untouched = reload(ctx)
    assert {untouched.status, untouched.stage_id} == {:open, ctx.pending.id}
  end

  test "missing required criteria refuse the closure and leave the case in its stage" do
    ctx = setup!()

    FollowUp.create_closure_criterion!(
      %{track_id: ctx.track.id, kind: :manual_check, label: "Fiesta de bienvenida"},
      actor: ctx.admin
    )

    assert {:error, _} =
             CaseExit.move(
               ctx.follow_up,
               ctx.done,
               %{closure_reason_id: ctx.success.id},
               ctx.coordinator
             )

    untouched = reload(ctx)
    assert {untouched.status, untouched.stage_id} == {:open, ctx.pending.id}
  end
end
