defmodule SgAdminWeb.ConsolidationLiveTest do
  @moduledoc """
  Tablero de consolidación (`design_handoff_asistencia` ETAPA_9.md §5a,
  ETAPA_10.md §6b) y la configuración de rutas en `/admin/consolidation`: el
  tablero muestra los casos que la policy deja ver al actor, por ruta;
  avanzar deja la fila `:stage_change`; los filtros leen el responsable del
  caso; "+ persona" abre un caso en la primera etapa.
  """
  use SgAdminWeb.ConnCase, async: true

  @criterion_form "form[id^=new-criterion-]"

  import Phoenix.LiveViewTest
  import SgAdmin.FollowUpFixtures
  require Ash.Query

  alias SgAdmin.FollowUp

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.Groups.Membership
  alias SgAdmin.FollowUp.{Activity, FollowUpCase}

  defp admin_tab(view, track, tab),
    do: render_patch(view, ~p"/admin/consolidation?track=#{track.id}&tab=#{tab}")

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
    FollowUp.set_case_stage!(beto_case, %{stage_id: second.id}, actor: admin)

    open_case!(admin, track, person_in!(admin, other, "Carla Ajena"))
    person_in!(admin, group, "Dani Establecido")

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/consolidation")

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

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/consolidation")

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
    FollowUp.propose_case_closure!(asking, actor: leader)

    conn = log_in_user(conn, leader)

    {:ok, view, _html} = live(conn, ~p"/consolidation?filter=mine")
    assert has_element?(view, "article", "Ana Mía")
    refute has_element?(view, "article", "Beto Suelto")

    {:ok, view, _html} = live(conn, ~p"/consolidation?filter=unassigned")
    refute has_element?(view, "article", "Ana Mía")
    assert has_element?(view, "article", "Beto Suelto")

    {:ok, view, _html} = live(conn, ~p"/consolidation?filter=closure_requested")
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
        |> live(~p"/consolidation?track=#{ctx.track.id}")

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
        |> live(~p"/consolidation?track=#{ctx.track.id}")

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
        |> live(~p"/consolidation?track=#{ctx.track.id}")

      assert has_element?(view, "#card-#{ana.id}", "Sugerido: Lider Destino")

      {:ok, view, _html} =
        build_conn() |> log_in_user(leader) |> live(~p"/consolidation?track=#{ctx.track.id}")

      assert has_element?(view, "#card-#{ana.id}")
      refute has_element?(view, "#assign-#{ana.id}")
      refute has_element?(view, "a", "Registrar nuevo seguimiento")
    end

    test "team members see the capture shortcut", ctx do
      {:ok, view, _html} =
        build_conn()
        |> log_in_user(ctx.coordinator)
        |> live(~p"/consolidation?track=#{ctx.track.id}")

      assert has_element?(view, "a", "Registrar nuevo seguimiento")
    end
  end

  describe "Envejecidos (ETAPA_10.md §8, 10d)" do
    setup %{conn: conn} do
      admin = admin_actor()
      group = create_group!(admin, "Los Olivos")
      {leader, _} = leader_of!(admin, group)
      %{track: track, stages: [first, _second]} = track!(admin, group.organization_id)

      old_case =
        open_case!(admin, track, person_in!(admin, group, "Ana Antigua"), %{
          opened_at: DateTime.add(DateTime.utc_now(), -10 * 86_400, :second)
        })

      fresh_case = open_case!(admin, track, person_in!(admin, group, "Beto Reciente"))

      %{
        conn: conn,
        admin: admin,
        leader: leader,
        track: track,
        first: first,
        old_case: old_case,
        fresh_case: fresh_case
      }
    end

    test "the filter and the badges appear once the route sets a threshold", ctx do
      {:ok, view, _html} = ctx.conn |> log_in_user(ctx.leader) |> live(~p"/consolidation")

      refute has_element?(view, "button", "Envejecidos")
      refute has_element?(view, "#aged-#{ctx.old_case.id}")

      FollowUp.update_follow_up_track!(ctx.track, %{aging_days: 5}, actor: ctx.admin)

      {:ok, view, _html} = ctx.conn |> log_in_user(ctx.leader) |> live(~p"/consolidation")

      assert has_element?(view, "#aged-#{ctx.old_case.id}", "Sin contacto hace 10 días")
      refute has_element?(view, "#aged-#{ctx.fresh_case.id}")

      view |> element("button", "Envejecidos") |> render_click()

      assert has_element?(view, "#card-#{ctx.old_case.id}")
      refute has_element?(view, "#card-#{ctx.fresh_case.id}")
    end

    test "a step deadline marks the case that exceeds it", ctx do
      FollowUp.update_consolidation_stage!(ctx.first, %{sla_days: 3}, actor: ctx.admin)

      {:ok, view, _html} = ctx.conn |> log_in_user(ctx.leader) |> live(~p"/consolidation")

      assert has_element?(view, "#aged-#{ctx.old_case.id}", "Pasó el plazo del paso (10 días)")
      refute has_element?(view, "#aged-#{ctx.fresh_case.id}")
      assert has_element?(view, "button", "Envejecidos")
    end
  end

  test "a card shows required-criteria progress only when the track has criteria", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    {leader, _} = leader_of!(admin, group)
    %{track: track} = track!(admin, group.organization_id)
    with_chip = open_case!(admin, track, person_in!(admin, group, "Ana Con"))

    check =
      FollowUp.create_closure_criterion!(
        %{track_id: track.id, kind: :manual_check, label: "Fiesta"},
        actor: admin
      )

    FollowUp.create_closure_criterion!(
      %{track_id: track.id, kind: :manual_check, label: "Extra", required?: false},
      actor: admin
    )

    FollowUp.mark_case_check!(%{follow_up_case_id: with_chip.id, criterion_id: check.id},
      actor: leader
    )

    {:ok, view, _html} =
      conn |> log_in_user(leader) |> live(~p"/consolidation?track=#{track.id}")

    assert has_element?(view, "#progress-#{with_chip.id}", "Requisitos: 1/1")

    %{track: plain} = track!(admin, group.organization_id)
    plain_case = open_case!(admin, plain, person_in!(admin, group, "Beto Sin"))

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/consolidation?track=#{plain.id}")
    assert has_element?(view, "#card-#{plain_case.id}")
    refute has_element?(view, "#progress-#{plain_case.id}")
  end

  test "an admin sets the kind of a stage and cannot archive the initial one", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    %{track: track, stages: [first, second]} = track!(admin, group.organization_id)

    {:ok, view, _html} =
      conn |> log_in_user(admin) |> live(~p"/admin/consolidation?track=#{track.id}")

    admin_tab(view, track, "stages")

    # The initial stage's archive button is disabled.
    assert has_element?(view, "#stage-#{first.id} button[phx-click=toggle_archive][disabled]")

    view
    |> form("#stage-kind-#{second.id}", %{stage_id: second.id, kind: "lost"})
    |> render_change()

    assert FollowUp.get_consolidation_stage!(second.id, actor: admin).kind == :lost

    # Switching the initial stage away is rejected and keeps it initial.
    view
    |> form("#stage-kind-#{first.id}", %{stage_id: first.id, kind: "active"})
    |> render_change()

    assert FollowUp.get_consolidation_stage!(first.id, actor: admin).kind == :initial
  end

  test "an admin adds the same person to the team once per network", %{conn: conn} do
    admin = admin_actor()
    neftali = create_group!(admin, "Red Neftalí")
    efrain = create_group!(admin, "Red Efraín", neftali.organization_id)
    %{track: track} = track!(admin, neftali.organization_id)
    Ash.Seed.seed!(Profile, %{name: "Pastor Doble"})

    {:ok, view, _html} =
      conn |> log_in_user(admin) |> live(~p"/admin/consolidation?track=#{track.id}")

    admin_tab(view, track, "team")

    add = fn scope ->
      view
      |> form("form[id^=new-member-]", %{
        person: "Pastor Doble",
        role: "coordinator",
        scope: scope
      })
      |> render_submit()
    end

    add.(neftali.id)
    add.(efrain.id)

    assert has_element?(view, "#track-team", "Red Neftalí")
    assert has_element?(view, "#track-team", "Red Efraín")

    # The same person at the same scope is rejected.
    assert add.(neftali.id) =~ "ya está en el equipo con ese alcance"

    assert [_, _] =
             FollowUp.list_track_team_members!(
               actor: admin,
               query: [filter: [track_id: track.id]]
             )
  end

  describe "exit stages" do
    setup %{conn: conn} do
      admin = admin_actor()
      group = create_group!(admin, "Los Olivos")

      %{track: track, stages: [_pendiente, proceso, resuelto, perdido], reasons: [success, gone]} =
        track!(admin, group.organization_id,
          stages: ["Pendiente", "En proceso", "Resuelto", "Perdido"]
        )

      FollowUp.set_consolidation_stage_kind!(resuelto, %{kind: :done}, actor: admin)
      FollowUp.set_consolidation_stage_kind!(perdido, %{kind: :lost}, actor: admin)

      follow_up = open_case!(admin, track, person_in!(admin, group, "Ana Saliente"))
      FollowUp.set_case_stage!(follow_up, %{stage_id: proceso.id}, actor: admin)

      %{
        conn: log_in_user(conn, admin),
        admin: admin,
        track: track,
        follow_up: follow_up,
        proceso: proceso,
        resuelto: resuelto,
        perdido: perdido,
        success: success,
        gone: gone
      }
    end

    test "a working stage offers the next step and a separate «Perdido» action", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/consolidation?track=#{ctx.track.id}")
      card = "#card-#{ctx.follow_up.id}"

      assert has_element?(view, "#{card} button[phx-value-to='#{ctx.resuelto.id}']", "Avanzar")
      assert has_element?(view, "#{card} button[phx-value-to='#{ctx.perdido.id}']", "Perdido")
    end

    test "a case in an exit stage can't advance and goes back to a working stage", ctx do
      FollowUp.set_case_stage!(ctx.follow_up, %{stage_id: ctx.resuelto.id}, actor: ctx.admin)

      {:ok, view, _html} = live(ctx.conn, ~p"/consolidation?track=#{ctx.track.id}")
      card = "#card-#{ctx.follow_up.id}"

      refute has_element?(view, "#{card} button", "Avanzar")
      refute has_element?(view, "#{card} button[phx-value-to='#{ctx.perdido.id}']")
      assert has_element?(view, "#{card} button[phx-value-to='#{ctx.proceso.id}']", "Retroceder")
    end

    test "advancing to «Resuelto» asks for the reason and closes the case", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/consolidation?track=#{ctx.track.id}")
      card = "#card-#{ctx.follow_up.id}"

      view |> element("#{card} button[phx-value-to='#{ctx.resuelto.id}']") |> render_click()
      assert has_element?(view, "#closing-#{ctx.follow_up.id}", "Pasar a «Resuelto»")

      view
      |> form("#closing-#{ctx.follow_up.id}", %{
        closure_reason_id: ctx.success.id,
        closure_note: "Ya asiste"
      })
      |> render_submit()

      assert %{status: :closed, closure_reason_id: reason_id} =
               Ash.get!(FollowUp.FollowUpCase, ctx.follow_up.id, authorize?: false)

      assert reason_id == ctx.success.id
      assert has_element?(view, "#closed-#{ctx.follow_up.id}", "Integrado")
    end

    test "giving a case up as lost needs a note and keeps it open without one", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/consolidation?track=#{ctx.track.id}")
      card = "#card-#{ctx.follow_up.id}"

      view |> element("#{card} button[phx-value-to='#{ctx.perdido.id}']") |> render_click()

      view
      |> form("#closing-#{ctx.follow_up.id}", %{closure_reason_id: ctx.gone.id})
      |> render_submit()

      assert %{status: :open} =
               Ash.get!(FollowUp.FollowUpCase, ctx.follow_up.id, authorize?: false)

      view
      |> form("#closing-#{ctx.follow_up.id}", %{
        closure_reason_id: ctx.gone.id,
        closure_note: "Se mudó"
      })
      |> render_submit()

      assert %{status: :closed} =
               Ash.get!(FollowUp.FollowUpCase, ctx.follow_up.id, authorize?: false)
    end

    test "the server refuses to jump from one exit stage to another", ctx do
      done =
        FollowUp.set_case_stage!(ctx.follow_up, %{stage_id: ctx.resuelto.id}, actor: ctx.admin)

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.set_case_stage(done, %{stage_id: ctx.perdido.id}, actor: ctx.admin)
    end
  end

  test "a network coordinator gets the assign controls only on the cases they coordinate",
       %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    neftali = create_group!(admin, "Red Neftalí", org.id)
    efrain = create_group!(admin, "Red Efraín", org.id)
    %{track: track} = track!(admin, org.id)

    ana = person_in!(admin, neftali, "Ana de Neftalí")
    eva = person_in!(admin, efrain, "Eva de Efraín")
    open_case!(admin, track, ana)
    open_case!(admin, track, eva)

    # Coordinates Neftalí only, but also leads a group in Efraín, so sees Eva too.
    {user, profile} = leader_of!(admin, efrain, "Coordi y Líder")

    FollowUp.create_track_team_member!(
      %{
        track_id: track.id,
        profile_id: profile.id,
        role: :coordinator,
        scope_group_id: neftali.id
      },
      actor: admin
    )

    {:ok, view, _html} = conn |> log_in_user(user) |> live(~p"/consolidation?track=#{track.id}")

    assert has_element?(view, "#card-#{case_id(admin, ana)} select[aria-label^='Asignar a']")
    assert has_element?(view, "#card-#{case_id(admin, eva)}")
    refute has_element?(view, "#card-#{case_id(admin, eva)} select[aria-label^='Asignar a']")
  end

  defp case_id(admin, profile) do
    [follow_up] = FollowUp.list_follow_up_cases_for_profile!(profile.id, actor: admin)
    follow_up.id
  end

  test "an admin configures sources and closure criteria of a track", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    %{track: track} = track!(admin, group.organization_id)

    {:ok, view, _html} =
      conn |> log_in_user(admin) |> live(~p"/admin/consolidation?track=#{track.id}")

    admin_tab(view, track, "sources")
    view |> form("form[id^=new-source-]", %{name: "Tarjeta de visita"}) |> render_submit()
    assert has_element?(view, "#case-sources", "Tarjeta de visita")

    admin_tab(view, track, "criteria")
    view |> element("button", "Nuevo requisito") |> render_click()

    view
    |> form(@criterion_form, %{kind: "manual_check", label: "Fiesta de bienvenida"})
    |> render_submit()

    assert has_element?(view, "#closure-criteria", "Fiesta de bienvenida")

    # Submitting closes the form; reopen it for each new criterion.
    view |> element("button", "Nuevo requisito") |> render_click()
    view |> element("button[phx-value-kind=manual_count]") |> render_click()

    view
    |> form(@criterion_form, %{kind: "manual_count", label: "Lecciones", target: "8"})
    |> render_submit()

    assert has_element?(view, "#closure-criteria", "Contador manual, meta 8")

    view |> element("button", "Nuevo requisito") |> render_click()
    view |> element("button[phx-value-kind=attendance]") |> render_click()

    view
    |> form(@criterion_form, %{kind: "attendance", label: "Celebración", count: "2", weeks: "6"})
    |> render_submit()

    assert has_element?(view, "#closure-criteria", "Al menos 2 asistencias")
    assert has_element?(view, "#closure-criteria", "últimas 6 semanas")

    # Required <-> optional, and archiving.
    [first | _] = FollowUp.list_closure_criteria!(track.id, actor: admin)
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
      conn |> log_in_user(admin) |> live(~p"/admin/consolidation?track=#{track.id}")

    admin_tab(view, track, "criteria")
    view |> element("button", "Nuevo requisito") |> render_click()
    view |> element("button[phx-value-kind=time_elapsed]") |> render_click()

    html =
      view
      |> form(@criterion_form, %{kind: "time_elapsed", label: "Tiempo", days: "0"})
      |> render_submit()

    assert html =~ "los días debe ser mayor que 0"
    assert [] = FollowUp.list_closure_criteria!(track.id, actor: admin)
  end

  test "a track selector switches the columns", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    {leader, _} = leader_of!(admin, group)
    %{track: a, stages: [a_stage]} = track!(admin, group.organization_id, stages: ["Etapa A"])
    %{track: b, stages: [b_stage]} = track!(admin, group.organization_id, stages: ["Etapa B"])

    open_case!(admin, a, person_in!(admin, group, "Ana de A"))
    open_case!(admin, b, person_in!(admin, group, "Beto de B"))

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/consolidation?track=#{b.id}")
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

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/consolidation")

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
      FollowUp.list_follow_up_tracks!(actor: admin),
      &FollowUp.destroy_follow_up_track!(&1, actor: admin)
    )

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/consolidation")
    assert html =~ "Todavía no hay procesos de seguimiento"
  end

  test "an admin creates a track, adds and reorders stages, reasons and team", %{conn: conn} do
    admin = admin_actor()
    # The page works on `current_organization!` (single-org pilot), so the
    # track must live there rather than in a helper-made org.
    group = create_group!(admin, "Los Olivos")
    %{track: track, stages: [_first, second]} = track!(admin, group.organization_id)
    team_candidate = Ash.Seed.seed!(Profile, %{name: "Marta Equipo"})

    {:ok, view, _html} =
      conn |> log_in_user(admin) |> live(~p"/admin/consolidation?track=#{track.id}")

    view |> form("form[id^=new-stage-]", %{name: "Bautismo"}) |> render_submit()

    view
    |> element("#stage-#{second.id} button[phx-value-dir='up']")
    |> render_click()

    assert ["Discipulado", "Primera visita", "Bautismo"] =
             FollowUp.list_track_stages!(track.id, actor: admin) |> Enum.map(& &1.name)

    admin_tab(view, track, "reasons")

    view
    |> form("form[id^=new-reason-]", %{name: "Volvió a su país", outcome: "lost"})
    |> render_submit()

    assert has_element?(view, "#closure-reasons", "Volvió a su país")

    admin_tab(view, track, "team")

    view
    |> form("form[id^=new-member-]", %{person: team_candidate.name, role: "coordinator"})
    |> render_submit()

    assert has_element?(view, "#track-team", "Marta Equipo")

    # The role is editable in place.
    [member] =
      FollowUp.list_track_team_members!(actor: admin, query: [filter: [track_id: track.id]])

    view |> form("#role-#{member.id}", %{role: "capture"}) |> render_change()
    assert %{role: :capture} = Ash.reload!(member, authorize?: false)

    # Back to the list: the track card and "Nuevo proceso".
    view |> element("a", "‹ Procesos de seguimiento") |> render_click()

    view |> element("button", "Nuevo proceso") |> render_click()
    view |> form("#new-track", %{name: "Visita"}) |> render_submit()

    assert "Visita" in (FollowUp.list_follow_up_tracks!(actor: admin) |> Enum.map(& &1.name))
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

    {:ok, _view, html} = conn |> log_in_user(leader) |> live(~p"/people?filter=consolidation")
    assert html =~ "Ana Visita"
  end

  describe "admin track list and header" do
    setup %{conn: conn} do
      admin = admin_actor()
      group = create_group!(admin, "Los Olivos")
      %{track: track} = track!(admin, group.organization_id, name: "Ruta Alfa")
      %{track: other} = track!(admin, group.organization_id, name: "Ruta Beta")

      %{
        conn: log_in_user(conn, admin),
        admin: admin,
        org: group.organization_id,
        a: track,
        b: other
      }
    end

    test "search filters the list and 'Todas' includes archived tracks", ctx do
      FollowUp.destroy_follow_up_track!(ctx.b, actor: ctx.admin)

      {:ok, view, _html} = live(ctx.conn, ~p"/admin/consolidation")
      assert has_element?(view, "#track-#{ctx.a.id}")
      refute has_element?(view, "#track-#{ctx.b.id}")

      view |> element("a", "Todas") |> render_click()
      assert has_element?(view, "#track-#{ctx.b.id}", "Archivada")

      view |> form("#track-search", %{q: "alfa"}) |> render_change()
      assert has_element?(view, "#track-#{ctx.a.id}")
      refute has_element?(view, "#track-#{ctx.b.id}")

      view |> form("#track-search", %{q: "zzz"}) |> render_change()
      assert render(view) =~ "Ningún proceso coincide."
    end

    test "an archived track can be restored from the list", ctx do
      FollowUp.destroy_follow_up_track!(ctx.b, actor: ctx.admin)

      {:ok, view, _html} = live(ctx.conn, ~p"/admin/consolidation?filter=all")
      view |> element("#track-#{ctx.b.id} button", "Restaurar") |> render_click()

      assert is_nil(Ash.reload!(ctx.b, actor: ctx.admin).archived_at)
      refute has_element?(view, "#track-#{ctx.b.id}", "Archivada")
    end

    test "the public signup switch toggles the default track", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/admin/consolidation?track=#{ctx.a.id}")

      view |> element("button[phx-click=toggle_public_signup]") |> render_click()
      assert Ash.reload!(ctx.a, actor: ctx.admin).public_signup_default?
      assert render(view) =~ "entrarán a este proceso"

      view |> element("button[phx-click=toggle_public_signup]") |> render_click()
      refute Ash.reload!(ctx.a, actor: ctx.admin).public_signup_default?
    end

    test "the weekly report day is set on the track and each step can opt out", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/admin/consolidation?track=#{ctx.a.id}&tab=rules")

      # Without a report day there is nothing to opt out of.
      refute has_element?(view, "input[phx-click=toggle_requires_report]")

      view |> form("#report-weekday-form", %{weekday: "4"}) |> render_change()
      assert Ash.reload!(ctx.a, actor: ctx.admin).report_weekday == 4

      [stage | _] = FollowUp.list_track_stages!(ctx.a.id, actor: ctx.admin)
      assert stage.requires_report?

      view
      |> element("#rule-stage-#{stage.id} input[phx-click=toggle_requires_report]")
      |> render_click()

      refute Ash.reload!(stage, actor: ctx.admin).requires_report?

      view |> form("#report-weekday-form", %{weekday: ""}) |> render_change()
      assert is_nil(Ash.reload!(ctx.a, actor: ctx.admin).report_weekday)
    end

    test "tasks per step are added, shown with their due day and recipient, and archived", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/admin/consolidation?track=#{ctx.a.id}&tab=tasks")
      [stage | _] = FollowUp.list_track_stages!(ctx.a.id, actor: ctx.admin)

      assert has_element?(view, "#task-stage-#{stage.id}", "Sin tareas")

      view
      |> form("form[id^=new-task-#{stage.id}-]", %{
        body: "Hacer la primera visita",
        days: "3",
        assignee: "coordinator"
      })
      |> render_submit()

      assert [template] = FollowUp.list_stage_task_templates!(stage.id, actor: ctx.admin)
      assert %{body: "Hacer la primera visita", days: 3, assignee: :coordinator} = template

      assert has_element?(
               view,
               "#task-template-#{template.id}",
               "a 3 días · Coordinación"
             )

      view |> element("#task-template-#{template.id} button") |> render_click()

      assert [] == FollowUp.list_stage_task_templates!(stage.id, actor: ctx.admin)
      assert has_element?(view, "#task-stage-#{stage.id}", "Sin tareas")
    end

    test "an empty task text is rejected with a message", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/admin/consolidation?track=#{ctx.a.id}&tab=tasks")
      [stage | _] = FollowUp.list_track_stages!(ctx.a.id, actor: ctx.admin)

      html =
        view
        |> form("form[id^=new-task-#{stage.id}-]", %{body: "  ", days: "1", assignee: "owner"})
        |> render_submit()

      assert html =~ "Escribe qué hay que hacer."
      assert [] == FollowUp.list_stage_task_templates!(stage.id, actor: ctx.admin)
    end

    test "aging days on the route and a deadline per step are set and cleared", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/admin/consolidation?track=#{ctx.a.id}&tab=rules")

      view |> form("#aging-days-form", %{days: "7"}) |> render_change()
      assert Ash.reload!(ctx.a, actor: ctx.admin).aging_days == 7

      [stage | _] = FollowUp.list_track_stages!(ctx.a.id, actor: ctx.admin)
      view |> form("#sla-stage-#{stage.id}", %{days: "3"}) |> render_change()
      assert Ash.reload!(stage, actor: ctx.admin).sla_days == 3

      view |> form("#sla-stage-#{stage.id}", %{days: ""}) |> render_change()
      assert is_nil(Ash.reload!(stage, actor: ctx.admin).sla_days)

      view |> form("#aging-days-form", %{days: "0"}) |> render_change()
      assert is_nil(Ash.reload!(ctx.a, actor: ctx.admin).aging_days)
    end

    test "renaming a track saves it, and a duplicate name is rejected", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/admin/consolidation?track=#{ctx.a.id}")

      view |> form("#rename-track", %{name: "Ruta Gamma"}) |> render_change()
      assert Ash.reload!(ctx.a, actor: ctx.admin).name == "Ruta Gamma"

      html = view |> form("#rename-track", %{name: "Ruta Beta"}) |> render_change()
      assert html =~ "Ese nombre ya existe o está vacío."
      assert Ash.reload!(ctx.a, actor: ctx.admin).name == "Ruta Gamma"
    end

    test "archiving a track returns to the list", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/admin/consolidation?track=#{ctx.a.id}")

      view |> element("button", "Archivar proceso") |> render_click()
      assert_patch(view, ~p"/admin/consolidation")

      assert %{archived_at: %DateTime{}} =
               ctx.admin
               |> then(&FollowUp.list_all_follow_up_tracks!(actor: &1))
               |> Enum.find(&(&1.id == ctx.a.id))
    end

    test "adding a team member requires a name from the list", ctx do
      {:ok, view, _html} = live(ctx.conn, ~p"/admin/consolidation?track=#{ctx.a.id}&tab=team")

      html =
        view
        |> form("form[id^=new-member-]", %{person: "Nadie Existe", role: "capture"})
        |> render_submit()

      assert html =~ "Elige a una persona de la lista."

      assert [] =
               FollowUp.list_track_team_members!(
                 actor: ctx.admin,
                 query: [filter: [track_id: ctx.a.id]]
               )
    end
  end
end
