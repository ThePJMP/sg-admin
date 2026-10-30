defmodule SgAdmin.FollowUp.TrackMetricsTest do
  @moduledoc """
  The numbers of a route's metrics screen (ETAPA_10.md §8, 10d): the cohort
  of cases opened in the period (first contact, cycle, closing rate, origin,
  outcomes) and the "right now" view of the open ones (stages, aged).
  Time is moved by backdating `opened_at` and activity timestamps.
  """
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.{Activity, TrackMetrics}
  alias SgAdmin.Groups.Event

  defp days_ago(days), do: DateTime.add(DateTime.utc_now(), -round(days * 86_400), :second)
  defp after_days(from, days), do: DateTime.add(from, round(days * 86_400), :second)

  defp setup! do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")

    %{track: track, stages: [first, second], reasons: [success, lost]} =
      track!(admin, group.organization_id)

    %{
      admin: admin,
      group: group,
      track: track,
      first: first,
      second: second,
      success: success,
      lost: lost
    }
  end

  defp new_case!(ctx, name, opened_days_ago, attrs \\ %{}) do
    person = Ash.Seed.seed!(Profile, %{name: name})
    add_member!(ctx.admin, ctx.group, person)

    open_case!(
      ctx.admin,
      ctx.track,
      person,
      Map.merge(%{opened_at: days_ago(opened_days_ago)}, attrs)
    )
  end

  defp contact!(follow_up, at) do
    Ash.Seed.seed!(Activity, %{
      kind: :call,
      body: "Llamada",
      profile_id: follow_up.profile_id,
      inserted_at: at
    })
  end

  defp close!(ctx, follow_up, reason) do
    FollowUp.close_case_by_exception!(
      follow_up,
      %{closure_reason_id: reason.id, closure_note: "Prueba"},
      actor: ctx.admin
    )
  end

  defp metrics(ctx, opts \\ []), do: TrackMetrics.build(ctx.track, opts)

  test "a route without cases has empty figures" do
    ctx = setup!()

    assert %{
             kpis: %{
               cases: 0,
               still_open: 0,
               first_contact_median: nil,
               first_contact_fast_pct: nil,
               cycle_median_days: nil,
               success_rate: nil,
               aged: 0
             },
             origin: [],
             aged: []
           } = metrics(ctx)
  end

  describe "actor scope" do
    test "with an actor the figures cover only the cases that person sees" do
      ctx = setup!()
      {leader, _} = leader_of!(ctx.admin, ctx.group, "Lider Olivos")
      other_group = create_group!(ctx.admin, "Otra red", ctx.track.organization_id)
      {stranger, _} = leader_of!(ctx.admin, other_group, "Lider Ajeno")

      new_case!(ctx, "De los Olivos", 10)

      outsider = Ash.Seed.seed!(Profile, %{name: "De otra red"})
      add_member!(ctx.admin, other_group, outsider)
      open_case!(ctx.admin, ctx.track, outsider, %{opened_at: days_ago(10)})

      {_, coordinator} = team_user!(ctx.admin, ctx.track, :coordinator, "Coordi")
      coordinator_user = Ash.load!(coordinator, :user, authorize?: false).user

      cases = fn actor -> metrics(ctx, actor: actor).kpis.cases end

      assert cases.(leader) == 1
      assert cases.(stranger) == 1
      assert cases.(coordinator_user) == 2
      assert cases.(ctx.admin) == 2
      assert metrics(ctx).kpis.cases == 2
    end

    test "the aged list of a scoped actor leaves out cases they can't see" do
      ctx = setup!()
      FollowUp.update_follow_up_track!(ctx.track, %{aging_days: 5}, actor: ctx.admin)
      {leader, _} = leader_of!(ctx.admin, ctx.group, "Lider Olivos")
      other_group = create_group!(ctx.admin, "Otra red", ctx.track.organization_id)

      new_case!(ctx, "Mía", 30)
      outsider = Ash.Seed.seed!(Profile, %{name: "Ajena"})
      add_member!(ctx.admin, other_group, outsider)
      open_case!(ctx.admin, ctx.track, outsider, %{opened_at: days_ago(40)})

      result = metrics(ctx, actor: leader)

      assert result.aged_count == 1
      assert ["Mía"] == Enum.map(result.aged, & &1.follow_up.profile.name)
      assert [%{count: 1}, %{count: 0}] = Enum.map(result.stages, &Map.take(&1, [:count]))
    end
  end

  describe "period" do
    test "the cohort is the cases opened within it; «ahora» ignores it" do
      ctx = setup!()
      new_case!(ctx, "Reciente", 10)
      new_case!(ctx, "Antigua", 100)

      assert %{kpis: %{cases: 1, still_open: 1, open_now: 2}} = metrics(ctx, period: 90)
      assert %{kpis: %{cases: 2, open_now: 2}} = metrics(ctx, period: :all)
    end
  end

  describe "first contact" do
    test "median days from opening to the first human contact, and the share under 3 days" do
      ctx = setup!()
      fast = new_case!(ctx, "Rápida", 10)
      slow = new_case!(ctx, "Lenta", 10)
      new_case!(ctx, "Sin contacto", 10)

      contact!(fast, after_days(fast.opened_at, 2))
      contact!(slow, after_days(slow.opened_at, 4))

      assert %{kpis: %{contacted: 2, first_contact_median: 3.0, first_contact_fast_pct: 50}} =
               metrics(ctx)
    end

    test "contact before the case opened and system rows don't count" do
      ctx = setup!()
      follow_up = new_case!(ctx, "Ana", 10)

      contact!(follow_up, after_days(follow_up.opened_at, -3))

      Ash.Seed.seed!(Activity, %{
        kind: :stage_change,
        body: "Movido",
        profile_id: follow_up.profile_id,
        follow_up_case_id: follow_up.id,
        inserted_at: after_days(follow_up.opened_at, 1)
      })

      assert %{kpis: %{contacted: 0, first_contact_median: nil}} = metrics(ctx)

      contact!(follow_up, after_days(follow_up.opened_at, 1.5))
      assert %{kpis: %{contacted: 1, first_contact_median: 1.5}} = metrics(ctx)
    end
  end

  describe "closed cases" do
    test "cycle median and the success rate over the closed ones" do
      ctx = setup!()
      a = new_case!(ctx, "Ana", 10)
      b = new_case!(ctx, "Beto", 20)
      c = new_case!(ctx, "Carla", 30)
      new_case!(ctx, "Abierto", 5)

      close!(ctx, a, ctx.success)
      close!(ctx, b, ctx.success)
      close!(ctx, c, ctx.lost)

      assert %{
               kpis: %{
                 cases: 4,
                 still_open: 1,
                 closed: 3,
                 success: 2,
                 success_rate: 67,
                 cycle_median_days: 20
               }
             } = metrics(ctx)
    end

    test "outcomes group reasons by result and keep archived reasons" do
      ctx = setup!()
      a = new_case!(ctx, "Ana", 10)
      b = new_case!(ctx, "Beto", 10)
      c = new_case!(ctx, "Carla", 10)

      close!(ctx, a, ctx.success)
      close!(ctx, b, ctx.lost)
      close!(ctx, c, ctx.lost)
      FollowUp.destroy_closure_reason!(ctx.lost, actor: ctx.admin)

      assert [
               %{outcome: :success, total: 1, reasons: [%{name: "Integrado", count: 1}]},
               %{outcome: :lost, total: 2, reasons: [%{name: "Se mudó", count: 2}]},
               %{outcome: :other, total: 0, reasons: []}
             ] = metrics(ctx).outcomes
    end
  end

  describe "origin" do
    test "by event: cases, closed, success rate and cycle per event, with a row for none" do
      ctx = setup!()

      sunday =
        Ash.Seed.seed!(Event, %{
          title: "Celebración dominical",
          group_id: ctx.group.id,
          is_recurring?: false,
          date: ~D[2026-10-04]
        })

      won = new_case!(ctx, "Ana", 10, %{source_event_id: sunday.id})
      new_case!(ctx, "Beto", 10, %{source_event_id: sunday.id})
      new_case!(ctx, "Carla", 10)
      close!(ctx, won, ctx.success)

      assert [
               %{name: "Celebración dominical", cases: 2, closed: 1, success_rate: 100},
               %{name: "Sin evento de origen", cases: 1, closed: 0, success_rate: nil}
             ] = metrics(ctx, by: :event).origin
    end

    test "by source it groups by the route's source catalog" do
      ctx = setup!()

      card =
        FollowUp.create_case_source!(%{track_id: ctx.track.id, name: "Tarjeta de visita"},
          actor: ctx.admin
        )

      new_case!(ctx, "Ana", 10, %{source_id: card.id})
      new_case!(ctx, "Beto", 10)

      assert [%{name: "Tarjeta de visita", cases: 1}, %{name: "Sin fuente", cases: 1}] =
               metrics(ctx, by: :source).origin
    end
  end

  describe "right now" do
    test "stages count the open cases with their average days and aged ones" do
      ctx = setup!()
      FollowUp.update_follow_up_track!(ctx.track, %{aging_days: 5}, actor: ctx.admin)

      stuck = new_case!(ctx, "Estancada", 30)
      new_case!(ctx, "Reciente", 1)
      moved = new_case!(ctx, "Avanzada", 2)
      FollowUp.set_case_stage!(moved, %{stage_id: ctx.second.id}, actor: ctx.admin)
      closed = new_case!(ctx, "Cerrada", 3)
      close!(ctx, closed, ctx.success)

      assert [
               %{stage: %{name: "Primera visita"}, count: 2, aged: 1, avg_days: avg},
               %{stage: %{name: "Discipulado"}, count: 1, aged: 0}
             ] = metrics(ctx).stages

      assert avg == 15.5
      assert stuck.id
    end

    test "the aged list is sorted by time without contact, capped, and ignores the period" do
      ctx = setup!()
      FollowUp.update_follow_up_track!(ctx.track, %{aging_days: 5}, actor: ctx.admin)

      for {name, days} <- [
            {"A", 40},
            {"B", 30},
            {"C", 20},
            {"D", 15},
            {"E", 12},
            {"F", 9},
            {"Joven", 1}
          ] do
        new_case!(ctx, name, days)
      end

      result = metrics(ctx, period: 10)

      assert result.aged_count == 6
      assert ["A", "B", "C", "D", "E"] == Enum.map(result.aged, & &1.follow_up.profile.name)
      assert [%{idle_days: 40, aging?: true} | _] = result.aged
    end
  end
end
