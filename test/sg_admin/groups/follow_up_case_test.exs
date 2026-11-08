defmodule SgAdmin.Groups.FollowUpCaseTest do
  @moduledoc """
  Casos de seguimiento (`design_handoff_asistencia/ETAPA_10.md` §3–§5):
  apertura, responsable, etapas, la máquina de cierre (el líder propone, la
  coordinación decide) y quién ve qué.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.FollowUp
  alias SgAdmin.Accounts.Profile
  alias SgAdmin.FollowUp.Activity

  setup do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")

    %{track: track, stages: [first, second], reasons: [integrated, moved]} =
      track!(admin, group.organization_id)

    {leader, leader_profile} = leader_of!(admin, group)
    person = Ash.Seed.seed!(Profile, %{name: "Ana Nueva"})
    add_member!(admin, group, person)

    %{
      admin: admin,
      group: group,
      track: track,
      first: first,
      second: second,
      integrated: integrated,
      moved: moved,
      leader: leader,
      leader_profile: leader_profile,
      person: person
    }
  end

  defp activities(person, kind) do
    Activity
    |> Ash.Query.filter(profile_id == ^person.id and kind == ^kind)
    |> Ash.read!(authorize?: false)
  end

  describe "opening" do
    test "starts in the track's first stage and lands in the timeline", ctx do
      opened_at = ~U[2026-09-27 15:00:00.000000Z]

      case =
        open_case!(ctx.admin, ctx.track, ctx.person, %{
          source_note: "Domingo",
          opened_at: opened_at
        })

      assert case.stage_id == ctx.first.id
      assert case.status == :open
      assert case.opened_at == opened_at

      assert [%{follow_up_case_id: id, body: "Caso abierto en " <> _}] =
               activities(ctx.person, :case_opened)

      assert id == case.id
    end

    test "a track without stages cannot take cases", ctx do
      %{track: empty} = track!(ctx.admin, ctx.group.organization_id, stages: [])

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.open_follow_up_case(%{profile_id: ctx.person.id, track_id: empty.id},
                 actor: ctx.admin
               )
    end

    test "one open case per person and track, but a new cycle after closing", ctx do
      first = open_case!(ctx.admin, ctx.track, ctx.person)

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.open_follow_up_case(%{profile_id: ctx.person.id, track_id: ctx.track.id},
                 actor: ctx.admin
               )

      FollowUp.close_case_by_exception!(
        first,
        %{closure_reason_id: ctx.moved.id, closure_note: "Se fue"},
        actor: ctx.admin
      )

      assert %{status: :open} = open_case!(ctx.admin, ctx.track, ctx.person)
    end

    test "capture team opens for anyone; a leader only for their own people; outsiders never",
         ctx do
      {capture, _} = team_user!(ctx.admin, ctx.track, :capture)
      stranger = Ash.Seed.seed!(Profile, %{name: "Ajena"})

      assert %{} = open_case!(capture, ctx.track, stranger)
      assert %{} = open_case!(ctx.leader, ctx.track, ctx.person)

      other_group = create_group!(ctx.admin, "Otra red", ctx.group.organization_id)
      {outsider, _} = leader_of!(ctx.admin, other_group, "Lider Ajeno")
      third = Ash.Seed.seed!(Profile, %{name: "Tercera"})
      add_member!(ctx.admin, ctx.group, third)

      assert {:error, %Ash.Error.Forbidden{}} =
               FollowUp.open_follow_up_case(%{profile_id: third.id, track_id: ctx.track.id},
                 actor: outsider
               )
    end
  end

  describe "owner" do
    test "an admin can hand a case to a leader outside any group they manage", ctx do
      other_group = create_group!(ctx.admin, "Otra red", ctx.group.organization_id)
      {_outsider, outsider_profile} = leader_of!(ctx.admin, other_group, "Lider Ajeno")
      case = open_case!(ctx.admin, ctx.track, ctx.person)

      assigned =
        FollowUp.assign_case_owner!(case, %{owner_id: outsider_profile.id}, actor: ctx.admin)

      assert assigned.owner_id == outsider_profile.id
    end

    test "an owner outside the leader's reach is locked, but an admin can replace them", ctx do
      other_group = create_group!(ctx.admin, "Otra red", ctx.group.organization_id)
      {_outsider, outsider_profile} = leader_of!(ctx.admin, other_group, "Lider Ajeno")
      case = open_case!(ctx.admin, ctx.track, ctx.person)

      locked =
        FollowUp.assign_case_owner!(case, %{owner_id: outsider_profile.id}, actor: ctx.admin)

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.assign_case_owner(locked, %{owner_id: ctx.leader_profile.id},
                 actor: ctx.leader
               )

      replaced =
        FollowUp.assign_case_owner!(locked, %{owner_id: ctx.leader_profile.id}, actor: ctx.admin)

      assert replaced.owner_id == ctx.leader_profile.id
    end

    test "the coordinator assigns any leader, logs a handoff and mirrors it on the profile",
         ctx do
      {coordinator, _} = team_user!(ctx.admin, ctx.track, :coordinator)
      case = open_case!(coordinator, ctx.track, ctx.person)

      assigned =
        FollowUp.assign_case_owner!(case, %{owner_id: ctx.leader_profile.id}, actor: coordinator)

      assert assigned.owner_id == ctx.leader_profile.id

      assert Ash.get!(Profile, ctx.person.id, authorize?: false).follow_up_owner_id ==
               ctx.leader_profile.id

      assert [%{follow_up_case_id: id}] = activities(ctx.person, :handoff)
      assert id == case.id

      # Same owner again: nothing new in the timeline.
      FollowUp.assign_case_owner!(assigned, %{owner_id: ctx.leader_profile.id},
        actor: coordinator
      )

      assert [_] = activities(ctx.person, :handoff)
    end

    test "only someone who leads a group can own a case", ctx do
      case = open_case!(ctx.admin, ctx.track, ctx.person)
      member = Ash.Seed.seed!(Profile, %{name: "Solo miembro"})
      add_member!(ctx.admin, ctx.group, member)

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.assign_case_owner(case, %{owner_id: member.id}, actor: ctx.admin)
    end

    test "a leader hands the case only to themselves or someone they manage", ctx do
      case = open_case!(ctx.leader, ctx.track, ctx.person)
      other_group = create_group!(ctx.admin, "Otra red", ctx.group.organization_id)
      {_, far_leader} = leader_of!(ctx.admin, other_group, "Lider Lejano")

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.assign_case_owner(case, %{owner_id: far_leader.id}, actor: ctx.leader)

      assert {:ok, %{owner_id: owner_id}} =
               FollowUp.assign_case_owner(case, %{owner_id: ctx.leader_profile.id},
                 actor: ctx.leader
               )

      assert owner_id == ctx.leader_profile.id
    end

    test "a leader can't displace an owner outside their subtree; the owner and the coordinator can",
         ctx do
      other_group = create_group!(ctx.admin, "Red del mentor", ctx.group.organization_id)
      {mentor, mentor_profile} = leader_of!(ctx.admin, other_group, "Mentor")
      {coordinator, _} = team_user!(ctx.admin, ctx.track, :coordinator)

      case = open_case!(coordinator, ctx.track, ctx.person)
      case = FollowUp.assign_case_owner!(case, %{owner_id: mentor_profile.id}, actor: coordinator)

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.assign_case_owner(case, %{owner_id: ctx.leader_profile.id},
                 actor: ctx.leader
               )

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.assign_case_owner(case, %{owner_id: nil}, actor: ctx.leader)

      assert {:ok, released} = FollowUp.assign_case_owner(case, %{owner_id: nil}, actor: mentor)
      assert released.owner_id == nil

      assert {:ok, again} =
               FollowUp.assign_case_owner(released, %{owner_id: mentor_profile.id},
                 actor: coordinator
               )

      assert again.owner_id == mentor_profile.id
    end

    test "assigning the profile owner while a case is open reassigns the case", ctx do
      case = open_case!(ctx.admin, ctx.track, ctx.person)

      assert {:ok, profile} =
               FollowUp.assign_profile_owner(ctx.person, ctx.leader_profile.id, actor: ctx.leader)

      assert profile.follow_up_owner_id == ctx.leader_profile.id

      assert FollowUp.get_follow_up_case!(case.id, authorize?: false).owner_id ==
               ctx.leader_profile.id
    end

    test "assigning the profile owner while a case is open still enforces scope", ctx do
      open_case!(ctx.admin, ctx.track, ctx.person)
      other_group = create_group!(ctx.admin, "Otra red", ctx.group.organization_id)
      {_, far_leader} = leader_of!(ctx.admin, other_group, "Lider Lejano")

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.assign_profile_owner(ctx.person, far_leader.id, actor: ctx.leader)
    end
  end

  describe "stages" do
    test "moving logs a stage_change tied to the case; a no-op logs nothing", ctx do
      case = open_case!(ctx.leader, ctx.track, ctx.person)

      moved = FollowUp.set_case_stage!(case, %{stage_id: ctx.second.id}, actor: ctx.leader)
      assert moved.stage_id == ctx.second.id

      assert [%{body: "Consolidación: Primera visita → Discipulado"}] =
               activities(ctx.person, :stage_change)

      FollowUp.set_case_stage!(moved, %{stage_id: ctx.second.id}, actor: ctx.leader)
      assert [_] = activities(ctx.person, :stage_change)
    end

    test "a stage of another track is rejected", ctx do
      %{stages: [foreign]} = track!(ctx.admin, ctx.group.organization_id, stages: ["Ajena"])
      case = open_case!(ctx.leader, ctx.track, ctx.person)

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.set_case_stage(case, %{stage_id: foreign.id}, actor: ctx.leader)
    end
  end

  describe "closing" do
    setup ctx do
      {coordinator, coordinator_profile} = team_user!(ctx.admin, ctx.track, :coordinator)
      case = open_case!(ctx.leader, ctx.track, ctx.person)

      Map.merge(ctx, %{
        coordinator: coordinator,
        coordinator_profile: coordinator_profile,
        case: case
      })
    end

    test "the leader proposes and cannot approve their own proposal", ctx do
      proposed = FollowUp.propose_case_closure!(ctx.case, actor: ctx.leader)
      assert proposed.status == :closure_requested
      assert proposed.closure_requested_by_id == ctx.leader_profile.id

      assert {:error, %Ash.Error.Forbidden{}} =
               FollowUp.approve_case_closure(
                 proposed,
                 %{closure_reason_id: ctx.integrated.id, closure_note: "Ya asiste"},
                 actor: ctx.leader
               )
    end

    test "the coordinator approves with a reason and the closure is recorded", ctx do
      proposed = FollowUp.propose_case_closure!(ctx.case, actor: ctx.leader)

      closed =
        FollowUp.approve_case_closure!(
          proposed,
          %{closure_reason_id: ctx.integrated.id, closure_note: "Ya está en su grupo"},
          actor: ctx.coordinator
        )

      assert closed.status == :closed
      assert closed.closed_by_id == ctx.coordinator_profile.id
      assert closed.closed_at
      assert closed.closure_snapshot == %{"exception" => false, "criteria" => []}
      assert [%{body: "Caso cerrado: Integrado"}] = activities(ctx.person, :case_closed)
    end

    test "approval needs a reason of the case's own track", ctx do
      proposed = FollowUp.propose_case_closure!(ctx.case, actor: ctx.leader)

      %{reasons: [foreign]} =
        track!(ctx.admin, ctx.group.organization_id, reasons: [{"Ajeno", :other}])

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.approve_case_closure(proposed, %{}, actor: ctx.coordinator)

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.approve_case_closure(proposed, %{closure_reason_id: foreign.id},
                 actor: ctx.coordinator
               )
    end

    test "only an open case can be proposed, only a proposal can be approved", ctx do
      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.approve_case_closure(ctx.case, %{closure_reason_id: ctx.integrated.id},
                 actor: ctx.coordinator
               )

      proposed = FollowUp.propose_case_closure!(ctx.case, actor: ctx.leader)

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.propose_case_closure(proposed, actor: ctx.leader)
    end

    test "returning to the owner needs a note and reopens the case", ctx do
      proposed = FollowUp.propose_case_closure!(ctx.case, actor: ctx.leader)

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.return_case_to_owner(proposed, %{}, actor: ctx.coordinator)

      returned =
        FollowUp.return_case_to_owner!(proposed, %{note: "Falta visitar a la familia"},
          actor: ctx.coordinator
        )

      assert returned.status == :open
      assert is_nil(returned.closure_requested_by_id)

      assert Enum.any?(
               activities(ctx.person, :case_update),
               &(&1.body =~ "Falta visitar a la familia")
             )
    end

    test "closing by exception needs reason and note, and is marked as such", ctx do
      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.close_case_by_exception(ctx.case, %{closure_reason_id: ctx.moved.id},
                 actor: ctx.coordinator
               )

      closed =
        FollowUp.close_case_by_exception!(
          ctx.case,
          %{closure_reason_id: ctx.moved.id, closure_note: "Se mudó de ciudad"},
          actor: ctx.coordinator
        )

      assert closed.closure_snapshot["exception"] == true

      assert [%{body: "Caso cerrado: Se mudó (por excepción)"}] =
               activities(ctx.person, :case_closed)

      assert {:error, %Ash.Error.Forbidden{}} =
               FollowUp.close_case_by_exception(
                 ctx.case,
                 %{closure_reason_id: ctx.moved.id, closure_note: "x"},
                 actor: ctx.leader
               )
    end

    test "a success closure needs a reached contact since opening, or a note", ctx do
      proposed = FollowUp.propose_case_closure!(ctx.case, actor: ctx.leader)

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.approve_case_closure(proposed, %{closure_reason_id: ctx.integrated.id},
                 actor: ctx.coordinator
               )

      # An attempt that did not reach them doesn't count.
      Ash.Seed.seed!(Activity, %{
        kind: :call,
        outcome: :not_reached,
        body: "No contestó",
        profile_id: ctx.person.id
      })

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.approve_case_closure(proposed, %{closure_reason_id: ctx.integrated.id},
                 actor: ctx.coordinator
               )

      Ash.Seed.seed!(Activity, %{
        kind: :call,
        outcome: :reached,
        body: "Habló con él",
        profile_id: ctx.person.id
      })

      assert {:ok, %{status: :closed}} =
               FollowUp.approve_case_closure(proposed, %{closure_reason_id: ctx.integrated.id},
                 actor: ctx.coordinator
               )
    end

    test "a lost reason needs neither contact nor note", ctx do
      proposed = FollowUp.propose_case_closure!(ctx.case, actor: ctx.leader)

      assert {:ok, %{status: :closed}} =
               FollowUp.approve_case_closure(proposed, %{closure_reason_id: ctx.moved.id},
                 actor: ctx.coordinator
               )
    end

    test "reopening a case closed from an exit stage puts it back in the initial stage", ctx do
      FollowUp.set_consolidation_stage_kind!(ctx.second, %{kind: :done}, actor: ctx.admin)
      parked = FollowUp.set_case_stage!(ctx.case, %{stage_id: ctx.second.id}, actor: ctx.admin)

      closed =
        FollowUp.close_case_by_exception!(
          parked,
          %{closure_reason_id: ctx.moved.id, closure_note: "Prueba"},
          actor: ctx.coordinator
        )

      assert closed.stage_id == ctx.second.id
      reopened = FollowUp.reopen_case!(closed, actor: ctx.coordinator)
      assert reopened.stage_id == ctx.first.id
    end

    test "reopening keeps a case closed from a working stage where it was", ctx do
      closed =
        FollowUp.close_case_by_exception!(
          ctx.case,
          %{closure_reason_id: ctx.moved.id, closure_note: "Prueba"},
          actor: ctx.coordinator
        )

      assert FollowUp.reopen_case!(closed, actor: ctx.coordinator).stage_id == ctx.case.stage_id
    end

    test "reopening is the coordinator's and fails if another case is already open", ctx do
      closed =
        FollowUp.close_case_by_exception!(
          ctx.case,
          %{closure_reason_id: ctx.moved.id, closure_note: "Prueba"},
          actor: ctx.coordinator
        )

      assert {:error, %Ash.Error.Forbidden{}} = FollowUp.reopen_case(closed, actor: ctx.leader)

      reopened = FollowUp.reopen_case!(closed, actor: ctx.coordinator)
      assert reopened.status == :open
      assert is_nil(reopened.closed_at) and is_nil(reopened.closure_reason_id)

      closed_again =
        FollowUp.close_case_by_exception!(
          reopened,
          %{closure_reason_id: ctx.moved.id, closure_note: "Otra vez"},
          actor: ctx.coordinator
        )

      open_case!(ctx.admin, ctx.track, ctx.person)

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.reopen_case(closed_again, actor: ctx.coordinator)
    end
  end

  describe "undoing a capture" do
    test "only the capturist, only while recent, open and unassigned", ctx do
      {capture, _} = team_user!(ctx.admin, ctx.track, :capture)
      {other_capture, _} = team_user!(ctx.admin, ctx.track, :capture, "Otra")
      case = open_case!(capture, ctx.track, ctx.person)

      assert {:error, %Ash.Error.Forbidden{}} =
               FollowUp.undo_case_capture(case, actor: other_capture)

      assert {:error, %Ash.Error.Forbidden{}} =
               FollowUp.undo_case_capture(case, actor: ctx.leader)

      assert :ok = FollowUp.undo_case_capture(case, actor: capture)
      assert [] = FollowUp.list_follow_up_cases_for_profile!(ctx.person.id, authorize?: false)
    end

    test "not after the window", ctx do
      {capture, capture_profile} = team_user!(ctx.admin, ctx.track, :capture)

      old =
        Ash.Seed.seed!(SgAdmin.FollowUp.FollowUpCase, %{
          profile_id: ctx.person.id,
          track_id: ctx.track.id,
          stage_id: ctx.first.id,
          opened_by_id: capture_profile.id,
          opened_at: DateTime.utc_now(),
          inserted_at: DateTime.add(DateTime.utc_now(), -2, :hour)
        })

      assert {:error, %Ash.Error.Forbidden{}} = FollowUp.undo_case_capture(old, actor: capture)
    end
  end

  describe "visibility" do
    test "the owner, the track team and the leader of the subtree see it; others don't", ctx do
      case = open_case!(ctx.admin, ctx.track, ctx.person, %{owner_id: ctx.leader_profile.id})

      {capture, _} = team_user!(ctx.admin, ctx.track, :capture)
      other_group = create_group!(ctx.admin, "Otra red", ctx.group.organization_id)
      {outsider, _} = leader_of!(ctx.admin, other_group, "Lider Ajeno")

      ids = fn actor -> FollowUp.list_follow_up_cases!(actor: actor) |> Enum.map(& &1.id) end

      assert case.id in ids.(ctx.leader)
      assert case.id in ids.(capture)
      assert case.id in ids.(ctx.admin)
      refute case.id in ids.(outsider)
    end

    test "Profile.open_follow_up_case reflects the open case", ctx do
      assert is_nil(
               Ash.load!(ctx.person, :open_follow_up_case, authorize?: false).open_follow_up_case
             )

      case = open_case!(ctx.admin, ctx.track, ctx.person)

      assert Ash.load!(ctx.person, :open_follow_up_case, authorize?: false).open_follow_up_case.id ==
               case.id
    end
  end
end
