defmodule SgAdmin.FollowUp.CaseAgingTest do
  @moduledoc """
  Which cases have gone stale (ETAPA_10.md §8, 10d): no human contact for
  `aging_days`, or more than `sla_days` in the same stage. Time is moved with
  the `:today` option and by backdating `opened_at` / activity timestamps.
  """
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.{Activity, CaseAging}

  defp days_ago(days), do: DateTime.add(DateTime.utc_now(), -days * 86_400, :second)
  defp in_days(days), do: Date.add(SgAdmin.LocalDate.today(), days)

  defp setup! do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    %{track: track, stages: [first, second]} = track!(admin, group.organization_id)
    person = Ash.Seed.seed!(Profile, %{name: "Ana"})
    add_member!(admin, group, person)
    %{admin: admin, track: track, first: first, second: second, person: person}
  end

  defp open!(ctx, opened_days_ago) do
    open_case!(ctx.admin, ctx.track, ctx.person, %{opened_at: days_ago(opened_days_ago)})
  end

  defp watch_idle!(ctx, days),
    do: FollowUp.update_follow_up_track!(ctx.track, %{aging_days: days}, actor: ctx.admin)

  defp evaluate(follow_up, opts \\ []), do: CaseAging.evaluate([follow_up], opts)[follow_up.id]

  test "nothing is aged while no threshold is configured" do
    ctx = setup!()
    follow_up = open!(ctx, 90)

    assert %{aged?: false, aging?: false, over_sla?: false, idle_days: 90} = evaluate(follow_up)
  end

  test "a case parked in a done or lost stage is never aged" do
    ctx = setup!()
    watch_idle!(ctx, 1)
    FollowUp.update_consolidation_stage!(ctx.second, %{sla_days: 1}, actor: ctx.admin)
    follow_up = open!(ctx, 30)
    assert evaluate(follow_up).aged?

    {:ok, _} = FollowUp.set_consolidation_stage_kind(ctx.second, %{kind: :lost}, actor: ctx.admin)
    moved = FollowUp.set_case_stage!(follow_up, %{stage_id: ctx.second.id}, actor: ctx.admin)

    assert %{aged?: false, aging?: false, over_sla?: false} = evaluate(moved)
  end

  describe "aging_days (sin contacto)" do
    test "a case with no contact ages exactly at the threshold, counted from when it opened" do
      ctx = setup!()
      watch_idle!(ctx, 3)
      follow_up = open!(ctx, 0)

      refute evaluate(follow_up, today: in_days(2)).aging?
      assert %{aging?: true, aged?: true, idle_days: 3} = evaluate(follow_up, today: in_days(3))
    end

    test "a note on the person resets the clock; system rows don't" do
      ctx = setup!()
      watch_idle!(ctx, 3)
      follow_up = open!(ctx, 30)

      assert %{aging?: true, idle_days: 30} = evaluate(follow_up)

      Ash.Seed.seed!(Activity, %{
        kind: :stage_change,
        body: "Movido",
        profile_id: ctx.person.id,
        follow_up_case_id: follow_up.id,
        inserted_at: days_ago(1)
      })

      assert %{aging?: true, idle_days: 30} = evaluate(follow_up)

      Ash.Seed.seed!(Activity, %{
        kind: :note,
        body: "Hablamos",
        profile_id: ctx.person.id,
        inserted_at: days_ago(2)
      })

      assert %{aging?: false, idle_days: 2} = evaluate(follow_up)
    end

    test "a task (e.g. one a stage template creates) is not contact with the person" do
      ctx = setup!()
      watch_idle!(ctx, 5)
      follow_up = open!(ctx, 30)

      Ash.Seed.seed!(Activity, %{
        kind: :task,
        body: "Asignar un responsable",
        profile_id: ctx.person.id,
        follow_up_case_id: follow_up.id,
        inserted_at: days_ago(1)
      })

      assert %{aging?: true, idle_days: 30} = evaluate(follow_up)
    end

    test "a call that did not reach the person is not contact" do
      ctx = setup!()
      watch_idle!(ctx, 5)
      follow_up = open!(ctx, 30)

      Ash.Seed.seed!(Activity, %{
        kind: :call,
        outcome: :not_reached,
        body: "No contestó",
        profile_id: ctx.person.id,
        inserted_at: days_ago(1)
      })

      assert %{aging?: true, idle_days: 30} = evaluate(follow_up)
    end
  end

  describe "sla_days (plazo de la etapa)" do
    test "a case exceeds the stage's deadline only after more than sla_days there" do
      ctx = setup!()
      FollowUp.update_consolidation_stage!(ctx.first, %{sla_days: 3}, actor: ctx.admin)

      follow_up =
        ctx
        |> open!(0)
        |> then(&FollowUp.set_case_stage!(&1, %{stage_id: ctx.first.id}, actor: ctx.admin))

      refute evaluate(follow_up, today: in_days(3)).over_sla?

      assert %{over_sla?: true, aged?: true, stage_days: 4} =
               evaluate(follow_up, today: in_days(4))
    end

    test "moving to another stage restarts the stage clock" do
      ctx = setup!()
      FollowUp.update_consolidation_stage!(ctx.second, %{sla_days: 2}, actor: ctx.admin)
      follow_up = open!(ctx, 30)

      moved = FollowUp.set_case_stage!(follow_up, %{stage_id: ctx.second.id}, actor: ctx.admin)

      assert %{over_sla?: false, stage_days: 0} = evaluate(moved)
      assert %{over_sla?: true} = evaluate(moved, today: in_days(3))
    end

    test "a stage without sla_days never fires, however old the case" do
      ctx = setup!()
      follow_up = open!(ctx, 365)

      refute evaluate(follow_up).over_sla?
    end
  end

  test "evaluate/2 of an empty list is an empty map" do
    assert %{} == CaseAging.evaluate([])
  end
end
