defmodule SgAdminWeb.ConsolidationMetricsLiveTest do
  @moduledoc """
  Métricas de la ruta (`ETAPA_10.md` §8, 10d): solo las ve la coordinación de
  la ruta y admin; muestran la cohorte del periodo, el origen por evento o
  fuente, los pasos, los cierres y los envejecidos.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.FollowUp
  alias SgAdmin.Groups.Event

  defp days_ago(days), do: DateTime.add(DateTime.utc_now(), -days * 86_400, :second)

  setup do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")

    %{track: track, reasons: [success, lost]} = track!(admin, group.organization_id)
    FollowUp.update_follow_up_track!(track, %{aging_days: 5}, actor: admin)
    {leader, _} = leader_of!(admin, group)
    {coordinator, _} = team_user!(admin, track, :coordinator, "Coordi")

    sunday =
      Ash.Seed.seed!(Event, %{
        title: "Celebración dominical",
        group_id: group.id,
        is_recurring?: false,
        date: ~D[2026-10-04]
      })

    card =
      FollowUp.create_case_source!(%{track_id: track.id, name: "Tarjeta de visita"}, actor: admin)

    new_case = fn name, opened_days_ago, attrs ->
      person = Ash.Seed.seed!(Profile, %{name: name})
      add_member!(admin, group, person)

      open_case!(
        admin,
        track,
        person,
        Map.merge(%{opened_at: days_ago(opened_days_ago)}, attrs)
      )
    end

    won = new_case.("Ana Integrada", 20, %{source_event_id: sunday.id, source_id: card.id})
    lost_case = new_case.("Beto Perdido", 20, %{source_event_id: sunday.id})
    stale = new_case.("Carla Estancada", 15, %{})
    old = new_case.("Dani Antiguo", 100, %{})

    close = fn follow_up, reason ->
      FollowUp.close_case_by_exception!(
        follow_up,
        %{closure_reason_id: reason.id, closure_note: "Prueba"},
        actor: admin
      )
    end

    close.(won, success)
    close.(lost_case, lost)

    %{
      admin: admin,
      track: track,
      leader: leader,
      coordinator: coordinator,
      stale: stale,
      old: old
    }
  end

  defp visit(user, query \\ "") do
    {:ok, view, _html} =
      build_conn() |> log_in_user(user) |> live("/consolidation/metrics" <> query)

    view
  end

  test "someone who doesn't coordinate a route goes back to the board", ctx do
    assert {:error, {:live_redirect, %{to: "/consolidation", flash: flash}}} =
             build_conn() |> log_in_user(ctx.leader) |> live("/consolidation/metrics")

    assert flash["error"] =~ "coordinación"
  end

  test "the coordinator sees the cohort of the last 90 days", ctx do
    view = visit(ctx.coordinator)

    # Ana, Beto and Carla opened within 90 days; Dani (100) is out of the cohort.
    assert has_element?(view, "#kpi-cases", "3")
    assert has_element?(view, "#kpi-cases", "1 siguen abiertos hoy")
    assert has_element?(view, "#kpi-success", "50 %")
    assert has_element?(view, "#kpi-success", "1 de 2 cerrados")
    assert has_element?(view, "#kpi-cycle", "20 días")
  end

  test "the period selector widens the cohort", ctx do
    view = visit(ctx.coordinator)

    view |> form("#period-form", %{periodo: "todo"}) |> render_change()

    assert has_element?(view, "#kpi-cases", "4")
    assert_patched(view, "/consolidation/metrics?periodo=todo&por=evento&track=#{ctx.track.id}")
  end

  test "origin is grouped by event and switches to source", ctx do
    view = visit(ctx.coordinator)

    assert has_element?(view, "#metrics-origin", "Celebración dominical")
    assert has_element?(view, "#metrics-origin", "Sin evento de origen")
    refute has_element?(view, "#metrics-origin", "Tarjeta de visita")

    view |> element("#metrics-origin button", "Fuente") |> render_click()

    assert has_element?(view, "#metrics-origin", "Tarjeta de visita")
    assert has_element?(view, "#metrics-origin", "Sin fuente")
    refute has_element?(view, "#metrics-origin", "Celebración dominical")
    assert has_element?(view, "#metrics-origin button[aria-pressed=true]", "Fuente")
  end

  test "outcomes list the reasons by result", ctx do
    view = visit(ctx.coordinator)

    assert has_element?(view, "#outcome-success", "Integrado")
    assert has_element?(view, "#outcome-lost", "Se mudó")
    refute has_element?(view, "#outcome-other")
  end

  test "right now ignores the period: the aged list has the old case too", ctx do
    view = visit(ctx.coordinator)

    assert has_element?(view, "#aged-#{ctx.old.id}", "Dani Antiguo")
    assert has_element?(view, "#aged-#{ctx.old.id}", "Sin contacto hace 100 días")
    assert has_element?(view, "#aged-#{ctx.stale.id}", "Sin contacto hace 15 días")
    assert has_element?(view, "#kpi-aged", "2")
    assert has_element?(view, "#metrics-aged a", "Ver los 2 en el tablero")
  end

  test "an admin sees the route even without being on its team", ctx do
    assert has_element?(visit(ctx.admin), "#kpi-cases", "3")
  end

  test "the board links to the metrics only for the coordination", ctx do
    {:ok, board, _html} =
      build_conn() |> log_in_user(ctx.coordinator) |> live("/consolidation?track=#{ctx.track.id}")

    assert has_element?(board, "a", "Métricas")

    {:ok, board, _html} =
      build_conn() |> log_in_user(ctx.leader) |> live("/consolidation?track=#{ctx.track.id}")

    refute has_element?(board, "a", "Métricas")
  end
end
