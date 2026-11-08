defmodule SgAdminWeb.HomeLiveTest do
  @moduledoc """
  Covers the leader landing dashboard at `/` — the network panel of
  `design_handoff_asistencia` §2 (PLAN.md Etapa 3): the empty state for a
  user with no groups, the admin summary shown to an adminless-of-groups
  admin, the "no tracked event" state, and the event-scoped panel (event
  <select> + weekly compliance table) once attendance is being recorded.
  """
  use SgAdminWeb.ConnCase, async: true
  require Ash.Query

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Event, Group, GroupType, Meeting, Membership, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp create_group!(actor, name \\ "Grupo A") do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
      |> Ash.create!()

    Group
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org.id}, actor: actor)
    |> Ash.create!()
  end

  defp leader_actor(group) do
    admin = admin_actor()
    user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Lider", user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, profile_id: profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    user
  end

  defp sub_leader_actor(group) do
    admin = admin_actor()
    user = Ash.Seed.seed!(User, %{email: "sublider-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Sublider", user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, profile_id: profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    user
  end

  defp create_member!(actor, group, name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(:create, %{profile_id: profile.id, group_id: group.id},
      actor: actor
    )
    |> Ash.create!()

    profile
  end

  defp create_tracked_event!(actor, group) do
    group_type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoria #{System.unique_integer()}", organization_id: group.organization_id},
        actor: actor
      )
      |> Ash.create!()

    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        group_id: group.id,
        is_recurring?: false,
        title: "Retiro",
        date: ~D[2026-07-13],
        tracks_attendance?: true,
        reporting_group_type_id: group_type.id
      },
      actor: actor
    )
    |> Ash.create!()
  end

  defp mark_attendance!(actor, meeting, profile_id, status) do
    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(meeting_id == ^meeting.id and profile_id == ^profile_id)
      |> Ash.read!(actor: actor)

    attendance
    |> Ash.Changeset.for_update(:update, %{status: status}, actor: actor)
    |> Ash.update!()
  end

  test "a user leading no groups and without admin access sees the plain empty state", %{
    conn: conn
  } do
    user = Ash.Seed.seed!(User, %{email: "user-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Sin Grupo", user_id: user.id})

    {:ok, view, _html} =
      conn
      |> log_in_user(user)
      |> live(~p"/")

    assert has_element?(
             view,
             "p",
             "No lideras ningún grupo todavía. Contacta a un administrador."
           )
  end

  test "an admin leading no groups sees the admin summary cards instead", %{conn: conn} do
    admin = admin_actor()
    # Establish some catalog data so the summary counts are non-zero.
    create_group!(admin)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/")

    assert has_element?(view, "p", "acceso de administrador")
    assert has_element?(view, "*", "Organizaciones")
    assert has_element?(view, "a", "Ver panel")
    assert has_element?(view, "a", "Ver grupos")
  end

  test "a leader whose groups report no tracked event sees the empty-panel notice", %{conn: conn} do
    group = create_group!(admin_actor(), "Grupo Sin Eventos")
    leader = leader_actor(group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/")

    assert has_element?(view, "*", "Ningún grupo de tu red reporta un evento")
    refute has_element?(view, "p", "No lideras ningún grupo")
  end

  test "a leader with a tracked event sees the event-scoped panel", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Grupo Con Evento")
    leader = leader_actor(group)
    ana = create_member!(admin, group, "Ana")
    event = create_tracked_event!(admin, group)

    meeting =
      Meeting
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, event_id: event.id, week_date: ~D[2026-07-13]},
        actor: admin
      )
      |> Ash.create!()

    mark_attendance!(admin, meeting, ana.id, :present)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/")

    # Event <select> in the breadcrumb bar
    assert has_element?(view, "select[name='event_id'] option", "Retiro")
    # Métricas (own view, not on the inicio): compliance table + KPI
    {:ok, metrics, _html} = conn |> log_in_user(leader) |> live(~p"/?view=metrics")
    assert has_element?(metrics, "td", "Grupo Con Evento")
    assert has_element?(metrics, "*", "100.0%")
    assert has_element?(view, "a", "Pasar lista")
    assert has_element?(view, "#attendance-cta", "Pasar lista de esta semana")
    # metrics no longer hide behind a disclosure on the inicio
    refute has_element?(view, "summary", "Ver métricas de la red")
    # Alertas must be reachable on mobile (bottom nav) and from the panel card
    assert has_element?(view, ~s(nav[aria-label="Navegación principal"] a[href="/alerts"]))
    assert has_element?(view, ~s(main a[href="/alerts"]), "Nadie necesita contacto")
  end

  test "a network leader sees the groups that never registered attendance on Hoy", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Grupo Callado")
    leader = leader_actor(group)
    create_member!(admin, group, "Ana")
    create_tracked_event!(admin, group)

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/")

    assert has_element?(view, "*", "Sin registrar · 1")
    assert has_element?(view, "span", "Grupo Callado")
  end

  test "once this week's attendance is recorded the CTA becomes a confirmation", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Grupo Con Evento")
    leader = leader_actor(group)
    ana = create_member!(admin, group, "Ana")
    event = create_tracked_event!(admin, group)

    meeting =
      Meeting
      |> Ash.Changeset.for_create(
        :create,
        %{
          group_id: group.id,
          event_id: event.id,
          week_date: Date.beginning_of_week(SgAdmin.LocalDate.today())
        },
        actor: admin
      )
      |> Ash.create!()

    mark_attendance!(admin, meeting, ana.id, :present)

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/")

    assert has_element?(
             view,
             "#attendance-cta",
             "Grupo Con Evento · Presentes: 1 · Ausentes: 0 · Justificadas: 0"
           )

    assert has_element?(view, "#attendance-cta a", "Editar")
    # desktop header: outline «Editar lista» instead of the primary «Pasar lista»
    assert has_element?(view, "a.btn-outline", "Editar lista")
    refute has_element?(view, "a.btn-primary", "Pasar lista")
    refute has_element?(view, "#attendance-cta", "Pasar lista de esta semana")
  end

  test "inicio shows the four shortcuts with counts and no metrics disclosure", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Grupo Con Evento")
    leader = leader_actor(group)
    create_tracked_event!(admin, group)

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/")

    assert has_element?(view, "h2", "¿Qué quieres hacer?")

    for title <- [
          "Personas a quienes escribir",
          "Mis tareas",
          "Nuevos en el grupo",
          "Cómo va el grupo"
        ] do
      assert has_element?(view, "#home-shortcuts", title)
    end

    refute has_element?(view, "summary", "Ver métricas de la red")
    # no activity yet: the section is hidden rather than showing an empty state
    refute has_element?(view, "#recent-activity")
    # the metrics shortcut leads to the metrics view, which links back
    assert has_element?(view, ~s(#home-shortcuts a[href*="view=metrics"]))
    {:ok, metrics, _html} = conn |> log_in_user(leader) |> live(~p"/?view=metrics")
    assert has_element?(metrics, "a", "Volver al inicio")
    refute has_element?(metrics, "#home-shortcuts")
  end

  test "a task shows in the Mis tareas counter", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Grupo Con Evento")
    leader = leader_actor(group)
    create_tracked_event!(admin, group)

    profile =
      Ash.read_first!(Profile |> Ash.Query.filter(user_id == ^leader.id), authorize?: false)

    SgAdmin.FollowUp.add_activity_task!(
      %{
        body: "Tarea vencida",
        due_on: Date.add(SgAdmin.LocalDate.today(), -2),
        assigned_to_id: profile.id
      },
      actor: leader
    )

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/")

    assert has_element?(view, "#home-shortcuts", "1 vencidas")
  end

  test "a skipped meeting shows «Sin reunión» in the CTA confirmation", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Grupo Con Evento")
    leader = leader_actor(group)
    create_member!(admin, group, "Ana")
    event = create_tracked_event!(admin, group)

    meeting =
      Meeting
      |> Ash.Changeset.for_create(
        :create,
        %{
          group_id: group.id,
          event_id: event.id,
          week_date: Date.beginning_of_week(SgAdmin.LocalDate.today())
        },
        actor: admin
      )
      |> Ash.create!()

    SgAdmin.Groups.MeetingAttendanceGroup
    |> Ash.Query.filter(meeting_id == ^meeting.id and group_id == ^group.id)
    |> Ash.read_one!(actor: admin)
    |> Ash.Changeset.for_update(:skip, %{}, actor: admin)
    |> Ash.update!()

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/")

    assert has_element?(view, "#attendance-cta", "Sin reunión esta semana")
  end

  test "picking a different period patches the ?range param", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Grupo Periodo")
    leader = leader_actor(group)
    create_member!(admin, group, "Ana")
    event = create_tracked_event!(admin, group)

    Meeting
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, event_id: event.id, week_date: ~D[2026-07-13]},
      actor: admin
    )
    |> Ash.create!()

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/?view=metrics")

    view
    |> element("button", "3 meses")
    |> render_click()

    assert_patched(
      view,
      ~p"/?event_id=#{event.id}&range=3m&view=metrics&week=#{Date.to_iso8601(Date.beginning_of_week(SgAdmin.LocalDate.today()))}"
    )
  end

  test "?view=metrics selects the Métricas segment and shows only its sections", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Grupo Segmento")
    leader = leader_actor(group)
    create_member!(admin, group, "Ana")
    event = create_tracked_event!(admin, group)

    Meeting
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, event_id: event.id, week_date: ~D[2026-07-13]},
      actor: admin
    )
    |> Ash.create!()

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/?view=metrics")

    assert has_element?(view, "#panel-view-segment a[aria-current='page']", "Métricas")
    refute has_element?(view, "#panel-view-segment a[aria-current='page']", "Hoy")

    # switching back to Hoy patches the param away
    view |> element("#panel-view-segment a", "Hoy") |> render_click()

    assert_patched(
      view,
      ~p"/?event_id=#{event.id}&range=6w&week=#{Date.to_iso8601(Date.beginning_of_week(SgAdmin.LocalDate.today()))}"
    )
  end

  test "a route coordinator who leads no groups sees the cases waiting for them", %{conn: conn} do
    admin = SgAdmin.FollowUpFixtures.admin_actor()
    group = SgAdmin.FollowUpFixtures.create_group!(admin, "Los Olivos")
    %{track: track} = SgAdmin.FollowUpFixtures.track!(admin, group.organization_id)
    {coordinator, _} = SgAdmin.FollowUpFixtures.team_user!(admin, track, :coordinator, "Coordi")

    {:ok, view, _html} = conn |> log_in_user(coordinator) |> live(~p"/")
    refute has_element?(view, "#case-inbox")

    person = Ash.Seed.seed!(Profile, %{name: "Ana Nueva"})
    SgAdmin.FollowUpFixtures.add_member!(admin, group, person)
    SgAdmin.FollowUpFixtures.open_case!(admin, track, person)

    {:ok, view, _html} = conn |> log_in_user(coordinator) |> live(~p"/")

    assert has_element?(view, "#case-inbox", track.name)
    assert has_element?(view, "#case-inbox a", "1 sin responsable")
  end

  test "Pendientes lists the overdue task first even when its day of month is larger", %{
    conn: conn
  } do
    admin = admin_actor()
    group = create_group!(admin)
    leader = leader_actor(group)

    profile =
      Ash.read_first!(Profile |> Ash.Query.filter(user_id == ^leader.id), authorize?: false)

    today = SgAdmin.LocalDate.today()

    # Un día de mes mayor en el pasado: comparado como mapa quedaría al final.
    for {body, offset} <- [{"Tarea vencida", -40}, {"Tarea próxima", 1}] do
      SgAdmin.FollowUp.add_activity_task!(
        %{body: body, due_on: Date.add(today, offset), assigned_to_id: profile.id},
        actor: leader
      )
    end

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/")
    html = render(view)

    {overdue, _} = :binary.match(html, "Tarea vencida")
    {soon, _} = :binary.match(html, "Tarea próxima")
    assert overdue < soon
  end

  describe "Mis actividades (Etapa 9c, participantes múltiples)" do
    defp profile_of!(user),
      do: Ash.read_first!(Profile |> Ash.Query.filter(user_id == ^user.id), authorize?: false)

    defp log_visit!(actor, target, body, participant_ids) do
      SgAdmin.FollowUp.log_activity!(
        %{kind: :visit, body: body, profile_id: target.id, participant_ids: participant_ids},
        actor: actor
      )
    end

    test "a sub-leader sees a visit the leader logged with them, but not one without them", %{
      conn: conn
    } do
      admin = admin_actor()
      group = create_group!(admin)
      leader = leader_actor(group)
      sub_leader = sub_leader_actor(group)
      leader_profile = profile_of!(leader)
      sub_leader_profile = profile_of!(sub_leader)
      together = create_member!(admin, group, "Visitada Juntos")
      alone = create_member!(admin, group, "Visitada Sola")

      log_visit!(leader, together, "Fuimos los dos", [leader_profile.id, sub_leader_profile.id])
      log_visit!(leader, alone, "Fui yo", [leader_profile.id])

      {:ok, view, _html} = conn |> log_in_user(sub_leader) |> live(~p"/")

      assert has_element?(view, "#recent-activity", "Visitada Juntos")
      refute has_element?(view, "#recent-activity", "Visitada Sola")
    end
  end

  describe "Primeros pasos (ETAPA_9.md §5g)" do
    test "an admin whose organization has no groups sees the checklist", %{conn: conn} do
      admin = admin_actor()
      SgAdmin.Groups.OrganizationSeed.seed("Iglesia Nueva")

      {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/")

      assert has_element?(view, "#first-steps", "Crear grupos")
      assert has_element?(view, "#first-steps", "Crear tipos de grupo")
    end

    test "the checklist gives way to the summary once groups exist", %{conn: conn} do
      admin = admin_actor()
      create_group!(admin)

      {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/")

      refute has_element?(view, "#first-steps")
    end
  end
end
