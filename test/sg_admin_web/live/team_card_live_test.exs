defmodule SgAdminWeb.TeamCardLiveTest do
  @moduledoc "«Tu equipo» on Hoy and the leader state on Gente › Líderes."
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import SgAdmin.FollowUpFixtures

  alias SgAdmin.FollowUp.Activity
  alias SgAdmin.Groups.Group

  defp setup! do
    admin = admin_actor()
    org = create_organization!(admin)
    north = create_group!(admin, "Norte", org.id)
    {boss, _} = leader_of!(admin, north, "Boss")
    group = Ash.Seed.seed!(Group, %{name: "A", organization_id: org.id, parent_id: north.id})
    {_user, leader} = leader_of!(admin, group, "Lider Parado")
    member = Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Miembro"})
    add_member!(admin, group, member)

    Ash.Seed.seed!(Activity, %{
      kind: :task,
      status: :pending,
      body: "Llamar",
      profile_id: member.id,
      assigned_to_id: leader.id,
      due_on: Date.add(SgAdmin.LocalDate.today(), -3)
    })

    %{boss: boss}
  end

  test "Hoy lists the leaders that need a look, with their load and state", %{conn: conn} do
    %{boss: boss} = setup!()

    {:ok, view, _html} = conn |> log_in_user(boss) |> live(~p"/")
    render_async(view)

    assert has_element?(view, "#team-card", "Tu equipo")
    assert has_element?(view, "#team-card", "Lider Parado")
    assert has_element?(view, "#team-card", "Sin movimiento")
    assert has_element?(view, "#team-card", "1 tarea vencida")
    assert has_element?(view, "#team-card", "sin acciones en 14 días")
  end

  test "Hoy shows a skeleton while the team loads, then the card", %{conn: conn} do
    %{boss: boss} = setup!()
    conn = log_in_user(conn, boss)

    # The static render goes out before the async result exists.
    assert conn |> get(~p"/") |> html_response(200) =~ "team-loading"

    {:ok, view, _html} = live(conn, ~p"/")
    render_async(view)
    refute has_element?(view, "#team-loading")
    assert has_element?(view, "#team-card", "Lider Parado")
  end

  test "Gente › Líderes shows the same state instead of a bare date", %{conn: conn} do
    %{boss: boss} = setup!()

    {:ok, view, _html} = conn |> log_in_user(boss) |> live(~p"/people?filter=leaders")

    # Until the states arrive the row falls back to the date-only label.
    assert has_element?(view, "*", "Lider Parado")
    render_async(view)

    assert has_element?(view, "*", "Sin movimiento")
    assert has_element?(view, "*", "1 tarea vencida")
  end

  test "a leader with no leaders under them gets no team card", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Solo")
    {leader, _} = leader_of!(admin, group)

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/")
    render_async(view)

    refute has_element?(view, "#team-card")
    refute has_element?(view, "#team-loading")
  end
end
