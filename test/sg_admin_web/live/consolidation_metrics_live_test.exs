defmodule SgAdminWeb.ConsolidationMetricsLiveTest do
  @moduledoc """
  Métricas de la ruta (`ETAPA_10.md` §8, 10d): cada quien ve las de los
  seguimientos que ve en el tablero (la coordinación de la ruta y admin, todos;
  un líder, los de su red); muestran la cohorte del periodo, el origen por
  evento o fuente, los pasos, los cierres y los envejecidos.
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

  describe "scope" do
    setup ctx do
      other_group = create_group!(ctx.admin, "Otra red", ctx.track.organization_id)
      outsider = Ash.Seed.seed!(Profile, %{name: "Eva Ajena"})
      add_member!(ctx.admin, other_group, outsider)
      open_case!(ctx.admin, ctx.track, outsider, %{opened_at: days_ago(10)})

      {stranger, _} = leader_of!(ctx.admin, other_group, "Lider Ajeno")
      Map.put(ctx, :stranger, stranger)
    end

    test "a leader sees the figures of their own network, not the whole route", ctx do
      view = visit(ctx.leader)

      assert has_element?(view, "#kpi-cases", "3")
      refute has_element?(view, "#metrics-aged", "Eva Ajena")
      assert has_element?(view, "#metrics-partial-scope", "tu red")
    end

    test "the route's coordination and admin see every case, without the notice", ctx do
      for user <- [ctx.coordinator, ctx.admin] do
        view = visit(user)

        assert has_element?(view, "#kpi-cases", "4")
        refute has_element?(view, "#metrics-partial-scope")
      end
    end

    test "a leader of another network sees only theirs", ctx do
      view = visit(ctx.stranger)

      assert has_element?(view, "#kpi-cases", "1")
      refute has_element?(view, "#kpi-success", "1 de")
      refute has_element?(view, "#metrics-aged", "Carla Estancada")
    end
  end

  test "a case parked in a lost stage is not aged and the stage reads as an exit", ctx do
    view = visit(ctx.coordinator)
    assert has_element?(view, "#metrics-aged", "Carla Estancada")

    [_initial, exit_stage] = FollowUp.list_track_stages!(ctx.track.id, actor: ctx.admin)

    FollowUp.set_consolidation_stage_kind!(exit_stage, %{kind: :lost}, actor: ctx.admin)
    FollowUp.set_case_stage!(ctx.stale, %{stage_id: exit_stage.id}, actor: ctx.admin)

    view = visit(ctx.coordinator)
    refute has_element?(view, "#metrics-aged", "Carla Estancada")
    assert has_element?(view, "#metrics-stage-#{exit_stage.id}", "etapa de salida")
  end

  test "a coordinator of just one network gets the partial-scope notice", ctx do
    network = create_group!(ctx.admin, "Red Neftalí", ctx.track.organization_id)
    {user, profile} = user_with_profile!("Coord de red")

    FollowUp.create_track_team_member!(
      %{
        track_id: ctx.track.id,
        profile_id: profile.id,
        role: :coordinator,
        scope_group_id: network.id
      },
      actor: ctx.admin
    )

    assert has_element?(visit(user), "#metrics-partial-scope")
  end

  defp user_with_profile!(name) do
    user =
      Ash.Seed.seed!(SgAdmin.Accounts.User, %{email: "#{System.unique_integer()}@example.com"})

    {user, Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})}
  end

  test "someone with no cases in sight sees an empty screen, not an error", _ctx do
    user = Ash.Seed.seed!(SgAdmin.Accounts.User, %{email: "sin-red@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Sin red", user_id: user.id})

    view = visit(user)

    assert has_element?(view, "#kpi-cases", "0")
    assert has_element?(view, "#metrics-aged", "Ningún seguimiento envejecido")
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

  test "the board links to the metrics for anyone who sees a route", ctx do
    for user <- [ctx.coordinator, ctx.leader] do
      {:ok, board, _html} =
        build_conn() |> log_in_user(user) |> live("/consolidation?track=#{ctx.track.id}")

      assert has_element?(board, "a", "Métricas")
    end
  end
end
