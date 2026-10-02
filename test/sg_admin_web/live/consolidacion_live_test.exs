defmodule SgAdminWeb.ConsolidacionLiveTest do
  @moduledoc """
  Tablero de consolidación (`design_handoff_asistencia` ETAPA_9.md §5a,
  ETAPA_10.md §6b) y la configuración de rutas en `/admin/consolidacion`: el
  tablero muestra los casos que la policy deja ver al actor, por ruta;
  avanzar deja la fila `:stage_change`; los filtros leen el responsable del
  caso; "+ persona" abre un caso en la primera etapa.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import SgAdmin.FollowUpFixtures
  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Accounts.Profile
  alias SgAdmin.Groups.{Activity, FollowUpCase, Membership}

  defp person_in!(admin, group, name) do
    profile = Ash.Seed.seed!(Profile, %{name: name})
    add_member!(admin, group, profile)
    profile
  end

  test "the board shows only cases the actor can see, by stage", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    other = create_group!(admin, "Otra red", group.organization_id)
    {leader, _} = leader_of!(admin, group)
    %{track: track, stages: [first, second]} = track!(admin, group.organization_id)

    open_case!(admin, track, person_in!(admin, group, "Ana Visita"))

    beto = person_in!(admin, group, "Beto Avanzado")
    beto_case = open_case!(admin, track, beto)
    Groups.set_case_stage!(beto_case, %{stage_id: second.id}, actor: admin)

    open_case!(admin, track, person_in!(admin, other, "Carla Ajena"))
    person_in!(admin, group, "Dani Establecido")

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/consolidacion")

    assert has_element?(view, "#stage-column-#{first.id}", "Ana Visita")
    assert has_element?(view, "#stage-column-#{second.id}", "Beto Avanzado")
    refute has_element?(view, "article", "Carla Ajena")
    refute has_element?(view, "article", "Dani Establecido")
  end

  test "advancing a card moves the case and logs it in the timeline", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    {leader, _} = leader_of!(admin, group)
    %{track: track, stages: [_first, second]} = track!(admin, group.organization_id)
    person = person_in!(admin, group, "Ana Visita")
    follow_up = open_case!(admin, track, person)

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/consolidacion")

    view |> element("#card-#{follow_up.id} button", "Avanzar") |> render_click()

    assert has_element?(view, "#stage-column-#{second.id}", "Ana Visita")
    assert Ash.get!(FollowUpCase, follow_up.id, authorize?: false).stage_id == second.id

    assert Activity
           |> Ash.Query.filter(profile_id == ^person.id and kind == :stage_change)
           |> Ash.exists?(authorize?: false)
  end

  test "Míos, Sin responsable and Cierre solicitado filter by the case", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    {leader, leader_profile} = leader_of!(admin, group)
    %{track: track} = track!(admin, group.organization_id)

    open_case!(admin, track, person_in!(admin, group, "Ana Mía"), %{owner_id: leader_profile.id})
    open_case!(admin, track, person_in!(admin, group, "Beto Suelto"))

    asking = open_case!(admin, track, person_in!(admin, group, "Carla Pide"))
    Groups.propose_case_closure!(asking, actor: leader)

    conn = log_in_user(conn, leader)

    {:ok, view, _html} = live(conn, ~p"/consolidacion?filtro=mios")
    assert has_element?(view, "article", "Ana Mía")
    refute has_element?(view, "article", "Beto Suelto")

    {:ok, view, _html} = live(conn, ~p"/consolidacion?filtro=sin_responsable")
    refute has_element?(view, "article", "Ana Mía")
    assert has_element?(view, "article", "Beto Suelto")

    {:ok, view, _html} = live(conn, ~p"/consolidacion?filtro=cierre")
    assert has_element?(view, "article", "Carla Pide")
    refute has_element?(view, "article", "Beto Suelto")
  end

  describe "Sin asignar inbox (ETAPA_10.md §6b)" do
    setup do
      admin = admin_actor()
      group = create_group!(admin, "Los Olivos")
      %{track: track} = track!(admin, group.organization_id)
      {coordinator, _} = team_user!(admin, track, :coordinator, "Coordi")
      {_, owner} = leader_of!(admin, group, "Lider Destino")
      %{admin: admin, group: group, track: track, coordinator: coordinator, owner: owner}
    end

    test "the coordinator assigns a card from the board", ctx do
      ana = open_case!(ctx.admin, ctx.track, person_in!(ctx.admin, ctx.group, "Ana Sin"))

      {:ok, view, _html} =
        build_conn()
        |> log_in_user(ctx.coordinator)
        |> live(~p"/consolidacion?ruta=#{ctx.track.id}")

      view
      |> form("#assign-#{ana.id}", %{owner_id: ctx.owner.id})
      |> render_change()

      assert Ash.get!(FollowUpCase, ana.id, authorize?: false).owner_id == ctx.owner.id
      refute has_element?(view, "#assign-#{ana.id}")
    end

    test "bulk assignment moves every selected case", ctx do
      cases =
        for name <- ["Ana Sin", "Beto Sin", "Carla Sin"] do
          open_case!(ctx.admin, ctx.track, person_in!(ctx.admin, ctx.group, name))
        end

      [ana, beto, carla] = cases

      {:ok, view, _html} =
        build_conn()
        |> log_in_user(ctx.coordinator)
        |> live(~p"/consolidacion?ruta=#{ctx.track.id}")

      refute has_element?(view, "#bulk-assign")
      view |> element("#card-#{ana.id} input[type=checkbox]") |> render_click()
      view |> element("#card-#{beto.id} input[type=checkbox]") |> render_click()
      assert has_element?(view, "#bulk-assign", "2 seleccionados")

      view |> form("#bulk-assign", %{owner_id: ctx.owner.id}) |> render_submit()

      assert Ash.get!(FollowUpCase, ana.id, authorize?: false).owner_id == ctx.owner.id
      assert Ash.get!(FollowUpCase, beto.id, authorize?: false).owner_id == ctx.owner.id
      assert is_nil(Ash.get!(FollowUpCase, carla.id, authorize?: false).owner_id)
      refute has_element?(view, "#bulk-assign")
    end

    test "the suggestion shows on the card; a plain leader gets no assignment controls", ctx do
      {leader, _} = leader_of!(ctx.admin, ctx.group, "Lider Normal")

      ana =
        open_case!(ctx.admin, ctx.track, person_in!(ctx.admin, ctx.group, "Ana Sin"), %{
          suggested_owner_id: ctx.owner.id
        })

      {:ok, view, _html} =
        build_conn()
        |> log_in_user(ctx.coordinator)
        |> live(~p"/consolidacion?ruta=#{ctx.track.id}")

      assert has_element?(view, "#card-#{ana.id}", "Sugerido: Lider Destino")

      {:ok, view, _html} =
        build_conn() |> log_in_user(leader) |> live(~p"/consolidacion?ruta=#{ctx.track.id}")

      assert has_element?(view, "#card-#{ana.id}")
      refute has_element?(view, "#assign-#{ana.id}")
      refute has_element?(view, "a", "Capturar decisión")
    end

    test "team members see the capture shortcut", ctx do
      {:ok, view, _html} =
        build_conn()
        |> log_in_user(ctx.coordinator)
        |> live(~p"/consolidacion?ruta=#{ctx.track.id}")

      assert has_element?(view, "a", "Capturar decisión")
    end
  end

  test "a card shows required-criteria progress only when the track has criteria", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    {leader, _} = leader_of!(admin, group)
    %{track: track} = track!(admin, group.organization_id)
    with_chip = open_case!(admin, track, person_in!(admin, group, "Ana Con"))

    check =
      Groups.create_closure_criterion!(
        %{track_id: track.id, kind: :manual_check, label: "Fiesta"},
        actor: admin
      )

    Groups.create_closure_criterion!(
      %{track_id: track.id, kind: :manual_check, label: "Extra", required?: false},
      actor: admin
    )

    Groups.mark_case_check!(%{follow_up_case_id: with_chip.id, criterion_id: check.id},
      actor: leader
    )

    {:ok, view, _html} =
      conn |> log_in_user(leader) |> live(~p"/consolidacion?ruta=#{track.id}")

    assert has_element?(view, "#progress-#{with_chip.id}", "Requisitos: 1/1")

    %{track: plain} = track!(admin, group.organization_id)
    plain_case = open_case!(admin, plain, person_in!(admin, group, "Beto Sin"))

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/consolidacion?ruta=#{plain.id}")
    assert has_element?(view, "#card-#{plain_case.id}")
    refute has_element?(view, "#progress-#{plain_case.id}")
  end

  test "an admin configures sources and closure criteria of a track", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    %{track: track} = track!(admin, group.organization_id)

    {:ok, view, _html} =
      conn |> log_in_user(admin) |> live(~p"/admin/consolidacion?ruta=#{track.id}")

    view |> form("#new-source", %{name: "Tarjeta de visita"}) |> render_submit()
    assert has_element?(view, "#case-sources", "Tarjeta de visita")

    view
    |> form("#new-criterion", %{kind: "manual_check", label: "Fiesta de bienvenida"})
    |> render_submit()

    assert has_element?(view, "#closure-criteria", "Fiesta de bienvenida")

    view |> form("#new-criterion", %{kind: "manual_count"}) |> render_change()

    view
    |> form("#new-criterion", %{kind: "manual_count", label: "Lecciones", target: "8"})
    |> render_submit()

    assert has_element?(view, "#closure-criteria", "Contador manual, meta 8")

    view |> form("#new-criterion", %{kind: "attendance"}) |> render_change()

    view
    |> form("#new-criterion", %{kind: "attendance", label: "Celebración", count: "2", weeks: "6"})
    |> render_submit()

    assert has_element?(view, "#closure-criteria", "Al menos 2 asistencias")
    assert has_element?(view, "#closure-criteria", "últimas 6 semanas")

    # Required <-> optional, and archiving.
    [first | _] = Groups.list_closure_criteria!(track.id, actor: admin)
    view |> element("#criterion-#{first.id} button", "Obligatorio") |> render_click()
    assert has_element?(view, "#criterion-#{first.id} button", "Opcional")

    view |> element("#criterion-#{first.id} button", "Archivar") |> render_click()
    refute has_element?(view, "#criterion-#{first.id}")
  end

  test "an invalid criterion reports the problem instead of saving", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    %{track: track} = track!(admin, group.organization_id)

    {:ok, view, _html} =
      conn |> log_in_user(admin) |> live(~p"/admin/consolidacion?ruta=#{track.id}")

    view |> form("#new-criterion", %{kind: "time_elapsed"}) |> render_change()

    html =
      view
      |> form("#new-criterion", %{kind: "time_elapsed", label: "Tiempo", days: "0"})
      |> render_submit()

    assert html =~ "los días debe ser mayor que 0"
    assert [] = Groups.list_closure_criteria!(track.id, actor: admin)
  end

  test "a track selector switches the columns", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    {leader, _} = leader_of!(admin, group)
    %{track: a, stages: [a_stage]} = track!(admin, group.organization_id, stages: ["Etapa A"])
    %{track: b, stages: [b_stage]} = track!(admin, group.organization_id, stages: ["Etapa B"])

    open_case!(admin, a, person_in!(admin, group, "Ana de A"))
    open_case!(admin, b, person_in!(admin, group, "Beto de B"))

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/consolidacion?ruta=#{b.id}")
    assert has_element?(view, "#stage-column-#{b_stage.id}", "Beto de B")
    refute has_element?(view, "#stage-column-#{a_stage.id}")
    refute has_element?(view, "article", "Ana de A")
  end

  test "+ persona adds a guest to the chosen group and opens a case in the first stage", %{
    conn: conn
  } do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    {leader, _} = leader_of!(admin, group)
    %{stages: [first, _]} = track!(admin, group.organization_id)

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/consolidacion")

    view |> element("button", "+ persona") |> render_click()

    view
    |> form("#add-consolidation-person", %{name: "Eva Nueva", group_id: group.id})
    |> render_submit()

    assert has_element?(view, "#stage-column-#{first.id}", "Eva Nueva")

    [profile] =
      Profile |> Ash.Query.filter(name == "Eva Nueva") |> Ash.read!(authorize?: false)

    assert [%{kind: :guest}] =
             Membership
             |> Ash.Query.filter(profile_id == ^profile.id and group_id == ^group.id)
             |> Ash.read!(authorize?: false)
  end

  test "without tracks the board points to the admin configuration", %{conn: conn} do
    admin = admin_actor()
    create_group!(admin, "Los Olivos")
    # The test database may carry tracks from the 10a backfill; archive them.
    Enum.each(
      Groups.list_follow_up_tracks!(actor: admin),
      &Groups.destroy_follow_up_track!(&1, actor: admin)
    )

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/consolidacion")
    assert html =~ "Todavía no hay rutas de seguimiento"
  end

  test "an admin creates a track, adds and reorders stages, reasons and team", %{conn: conn} do
    admin = admin_actor()
    # The page works on `current_organization!` (single-org pilot), so the
    # track must live there rather than in a helper-made org.
    group = create_group!(admin, "Los Olivos")
    %{track: track, stages: [_first, second]} = track!(admin, group.organization_id)
    team_candidate = Ash.Seed.seed!(Profile, %{name: "Marta Equipo"})

    {:ok, view, _html} =
      conn |> log_in_user(admin) |> live(~p"/admin/consolidacion?ruta=#{track.id}")

    view |> element("button", "Nueva etapa") |> render_click()
    view |> form("#new-consolidation-stage", %{name: "Bautismo"}) |> render_submit()

    view
    |> element("#stage-#{second.id} button[phx-value-dir='up']")
    |> render_click()

    assert ["Discipulado", "Primera visita", "Bautismo"] =
             Groups.list_track_stages!(track.id, actor: admin) |> Enum.map(& &1.name)

    view |> form("#new-reason", %{name: "Volvió a su país", outcome: "lost"}) |> render_submit()
    assert has_element?(view, "#closure-reasons", "Volvió a su país")

    view
    |> form("#new-member", %{profile_id: team_candidate.id, role: "coordinator"})
    |> render_submit()

    assert has_element?(view, "#track-team", "Marta Equipo")

    view |> element("button", "Nueva ruta") |> render_click()
    view |> form("#new-track", %{name: "Visita"}) |> render_submit()

    assert "Visita" in (Groups.list_follow_up_tracks!(actor: admin) |> Enum.map(& &1.name))
  end

  test "the profile lists its cases and takes the owner from the open one", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    {leader, leader_profile} = leader_of!(admin, group)
    %{track: track} = track!(admin, group.organization_id, name: "Nuevo creyente")
    person = person_in!(admin, group, "Ana Visita")
    open_case!(admin, track, person, %{owner_id: leader_profile.id})

    {:ok, view, html} = conn |> log_in_user(leader) |> live(~p"/profiles/#{person.id}")

    assert has_element?(view, "#follow-up-cases", "Nuevo creyente")
    assert has_element?(view, "#follow-up-owner-from-case", "Lider Uno")
    refute has_element?(view, "#follow-up-owner-form")
    assert html =~ "Caso abierto"

    {:ok, _view, html} = conn |> log_in_user(leader) |> live(~p"/personas?filtro=consolidacion")
    assert html =~ "Ana Visita"
  end
end
