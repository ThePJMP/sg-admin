defmodule SgAdminWeb.ConsolidationReportsLiveTest do
  @moduledoc """
  Reportes de la semana (`ETAPA_10.md` §12, 10d): el responsable ve sus casos
  con el checklist, confirma lo manual, comenta y entrega; la coordinación ve
  quién no ha reportado; sin rutas que pidan reportes, la pantalla lo dice.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.FollowUp

  setup do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    %{track: track} = track!(admin, group.organization_id)
    {leader, leader_profile} = leader_of!(admin, group)
    {coordinator, _} = team_user!(admin, track, :coordinator, "Coordi")
    person = Ash.Seed.seed!(Profile, %{name: "Ana Visita"})
    add_member!(admin, group, person)
    follow_up = open_case!(admin, track, person, %{owner_id: leader_profile.id})

    fiesta =
      FollowUp.create_closure_criterion!(
        %{track_id: track.id, kind: :manual_check, label: "Fiesta de bienvenida"},
        actor: admin
      )

    # Monday: due from the first day of the week, whatever day the suite runs.
    track =
      FollowUp.update_follow_up_track!(track, %{report_weekday: 1}, actor: admin)

    %{
      admin: admin,
      track: track,
      leader: leader,
      coordinator: coordinator,
      follow_up: follow_up,
      fiesta: fiesta
    }
  end

  defp visit(user) do
    {:ok, view, _html} = build_conn() |> log_in_user(user) |> live(~p"/consolidation/reports")
    view
  end

  test "says so when no route asks for reports", ctx do
    FollowUp.update_follow_up_track!(ctx.track, %{report_weekday: nil}, actor: ctx.admin)

    assert has_element?(visit(ctx.leader), "#no-report-tracks")
  end

  test "the owner confirms a manual item, comments and delivers", ctx do
    view = visit(ctx.leader)

    assert has_element?(view, "#report-case-#{ctx.follow_up.id}", "Ana Visita")

    view
    |> element("#criterion-#{ctx.follow_up.id}-#{ctx.fiesta.id} button", "Marcar")
    |> render_click()

    assert has_element?(
             view,
             "#criterion-#{ctx.follow_up.id}-#{ctx.fiesta.id} button",
             "Desmarcar"
           )

    view
    |> form("#report-form-#{ctx.follow_up.id}", %{comment: "Va bien"})
    |> render_submit()

    refute has_element?(view, "#report-case-#{ctx.follow_up.id}")
    assert has_element?(view, "#delivered", "Ana Visita")
    assert has_element?(view, "#delivered", "Va bien")

    assert [%{comment: "Va bien", snapshot: %{"criteria" => [%{"met" => true}]}}] =
             FollowUp.list_case_reports!(authorize?: false)
  end

  test "someone who doesn't own the case sees nothing to deliver", ctx do
    view = visit(ctx.coordinator)

    refute has_element?(view, "#report-case-#{ctx.follow_up.id}")
  end

  test "the coordinator sees who hasn't reported, until they do", ctx do
    view = visit(ctx.coordinator)

    assert has_element?(view, "#coordination", "Ana Visita")
    refute has_element?(view, "#nobody-missing")

    FollowUp.submit_case_report!(%{follow_up_case_id: ctx.follow_up.id}, actor: ctx.leader)

    view = visit(ctx.coordinator)
    assert has_element?(view, "#nobody-missing")
    assert has_element?(view, "#coordination", "1 reporte entregado")
  end

  test "a coordinator of another network doesn't see who owes a report here", ctx do
    other_network = create_group!(ctx.admin, "Otra red", ctx.track.organization_id)
    own_network = create_group!(ctx.admin, "Red de Ana", ctx.track.organization_id)

    # Ana's case belongs to "Los Olivos"; neither network covers it.
    for {name, network} <- [{"Coord otra red", other_network}, {"Coord red de Ana", own_network}] do
      user = Ash.Seed.seed!(SgAdmin.Accounts.User, %{email: "#{System.unique_integer()}@x.mx"})
      profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})

      FollowUp.create_track_team_member!(
        %{
          track_id: ctx.track.id,
          profile_id: profile.id,
          role: :coordinator,
          scope_group_id: network.id
        },
        actor: ctx.admin
      )

      view = visit(user)
      assert has_element?(view, "#coordination")
      refute has_element?(view, "#coordination", "Ana Visita")
      assert has_element?(view, "#nobody-missing")
    end
  end

  test "a plain leader doesn't get the coordination block", ctx do
    refute has_element?(visit(ctx.leader), "#coordination")
  end
end
