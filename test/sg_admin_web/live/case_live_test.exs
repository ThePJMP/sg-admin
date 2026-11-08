defmodule SgAdminWeb.CaseLiveTest do
  @moduledoc """
  Detalle del caso (`design_handoff_asistencia/ETAPA_10.md` §6c): el líder
  propone el cierre, la coordinación aprueba/devuelve/cierra por
  excepción/reabre, y quien no puede ver el caso es devuelto al tablero.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.FollowUpCase

  setup do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    %{track: track, reasons: [integrated, _moved]} = track!(admin, group.organization_id)
    {leader, leader_profile} = leader_of!(admin, group)
    {coordinator, _} = team_user!(admin, track, :coordinator, "Coordi")
    person = Ash.Seed.seed!(Profile, %{name: "Ana Visita"})
    add_member!(admin, group, person)
    follow_up = open_case!(admin, track, person, %{owner_id: leader_profile.id})

    %{
      admin: admin,
      group: group,
      track: track,
      integrated: integrated,
      leader: leader,
      coordinator: coordinator,
      follow_up: follow_up,
      person: person
    }
  end

  test "the leader proposes the closure and then waits for the coordinator", ctx do
    {:ok, view, _html} =
      build_conn()
      |> log_in_user(ctx.leader)
      |> live(~p"/consolidation/cases/#{ctx.follow_up.id}")

    refute has_element?(view, "#approve-closure")
    refute has_element?(view, "#close-by-exception")

    view |> element("#propose-closure button", "Pedir cierre") |> render_click()

    assert has_element?(view, "#case-status", "Cierre pendiente de aprobar")
    assert has_element?(view, "#closure-requested")

    assert Ash.get!(FollowUpCase, ctx.follow_up.id, authorize?: false).status ==
             :closure_requested
  end

  test "the timeline renders a pending task with its assignee", ctx do
    Ash.Seed.seed!(SgAdmin.FollowUp.Activity, %{
      kind: :task,
      status: :pending,
      body: "Llamar a Ana",
      profile_id: ctx.person.id,
      follow_up_case_id: ctx.follow_up.id,
      assigned_to_id: ctx.person.id
    })

    {:ok, _view, html} =
      build_conn()
      |> log_in_user(ctx.leader)
      |> live(~p"/consolidation/cases/#{ctx.follow_up.id}")

    assert html =~ "Tarea · Ana Visita"
  end

  test "the timeline includes notes about the person made after the case opened", ctx do
    FollowUp.log_activity!(
      %{kind: :note, body: "Nota suelta sobre Ana", profile_id: ctx.person.id},
      actor: ctx.leader
    )

    {:ok, view, _html} =
      build_conn()
      |> log_in_user(ctx.leader)
      |> live(~p"/consolidation/cases/#{ctx.follow_up.id}")

    assert has_element?(view, "#case-timeline", "Nota suelta sobre Ana")
  end

  test "a contact logged from the case is linked to it and shows in the timeline", ctx do
    {:ok, view, _html} =
      build_conn()
      |> log_in_user(ctx.leader)
      |> live(~p"/consolidation/cases/#{ctx.follow_up.id}")

    view |> element("#case-contact button", "Anotar contacto") |> render_click()

    view
    |> form("#case-contact-form", %{kind: "call", body: "Hablamos del curso"})
    |> render_submit()

    assert has_element?(view, "#case-timeline", "Hablamos del curso")
  end

  test "the coordinator approves with a reason and can reopen", ctx do
    FollowUp.propose_case_closure!(ctx.follow_up, actor: ctx.leader)

    {:ok, view, _html} =
      build_conn()
      |> log_in_user(ctx.coordinator)
      |> live(~p"/consolidation/cases/#{ctx.follow_up.id}")

    view
    |> form("#approve-closure-form", %{
      closure_reason_id: ctx.integrated.id,
      closure_note: "Listo"
    })
    |> render_submit()

    assert has_element?(view, "#case-status", "Cerrado")
    assert has_element?(view, "#case-closure", "Integrado")
    assert has_element?(view, "#case-timeline", "Caso cerrado: Integrado")

    view |> element("#case-closure button", "Reabrir") |> render_click()
    assert has_element?(view, "#case-status", "Abierto")
  end

  test "the coordinator returns a proposal with a note", ctx do
    FollowUp.propose_case_closure!(ctx.follow_up, actor: ctx.leader)

    {:ok, view, _html} =
      build_conn()
      |> log_in_user(ctx.coordinator)
      |> live(~p"/consolidation/cases/#{ctx.follow_up.id}")

    view |> form("#return-form", %{note: "Falta el curso"}) |> render_submit()

    assert has_element?(view, "#case-status", "Abierto")
    assert has_element?(view, "#case-timeline", "Falta el curso")
  end

  test "the coordinator can close by exception and reassign the owner", ctx do
    {_, other_profile} = leader_of!(ctx.admin, ctx.group, "Lider Dos")

    {:ok, view, _html} =
      build_conn()
      |> log_in_user(ctx.coordinator)
      |> live(~p"/consolidation/cases/#{ctx.follow_up.id}")

    view |> form("#case-owner-form", %{owner_id: other_profile.id}) |> render_change()
    assert has_element?(view, "#case-timeline", "Lider Uno → Lider Dos")

    view
    |> form("#exception-form", %{closure_reason_id: ctx.integrated.id, closure_note: "Pedido"})
    |> render_submit()

    assert has_element?(view, "#case-closure", "sin completar")
  end

  test "someone who cannot see the case goes back to the board", ctx do
    other_group = create_group!(ctx.admin, "Otra red", ctx.group.organization_id)
    {outsider, _} = leader_of!(ctx.admin, other_group, "Lider Ajeno")

    assert {:error, {:live_redirect, %{to: "/consolidation"}}} =
             build_conn()
             |> log_in_user(outsider)
             |> live(~p"/consolidation/cases/#{ctx.follow_up.id}")
  end

  describe "requisitos de cierre" do
    setup ctx do
      fiesta =
        FollowUp.create_closure_criterion!(
          %{track_id: ctx.track.id, kind: :manual_check, label: "Fiesta de bienvenida"},
          actor: ctx.admin
        )

      lessons =
        FollowUp.create_closure_criterion!(
          %{
            track_id: ctx.track.id,
            kind: :manual_count,
            label: "Lecciones del manual",
            params: %{"target" => 3}
          },
          actor: ctx.admin
        )

      Map.merge(ctx, %{fiesta: fiesta, lessons: lessons})
    end

    defp open_case(ctx, user) do
      {:ok, view, _html} =
        build_conn() |> log_in_user(user) |> live(~p"/consolidation/cases/#{ctx.follow_up.id}")

      view
    end

    test "the checklist shows what is missing and blocks proposing the closure", ctx do
      view = open_case(ctx, ctx.leader)

      assert has_element?(view, "#criterion-#{ctx.fiesta.id}", "Fiesta de bienvenida")
      assert has_element?(view, "#criterion-#{ctx.lessons.id}", "0 de 3")
      assert has_element?(view, "#closure-missing", "Fiesta de bienvenida")
      assert has_element?(view, "#propose-closure button[disabled]", "Pedir cierre")
    end

    test "the leader marks a check and updates the lesson counter until closure unlocks", ctx do
      view = open_case(ctx, ctx.leader)

      view
      |> element("#criterion-#{ctx.fiesta.id} button", "Marcar")
      |> render_click()

      assert has_element?(view, "#criterion-#{ctx.fiesta.id} button", "Desmarcar")

      view |> form("#count-form-#{ctx.lessons.id}", %{value: "2"}) |> render_submit()
      assert has_element?(view, "#criterion-#{ctx.lessons.id}", "2 de 3")
      assert has_element?(view, "#propose-closure button[disabled]")

      view |> form("#count-form-#{ctx.lessons.id}", %{value: "3"}) |> render_submit()
      refute has_element?(view, "#closure-missing")
      refute has_element?(view, "#propose-closure button[disabled]")

      view |> element("#propose-closure button", "Pedir cierre") |> render_click()
      assert has_element?(view, "#case-status", "Cierre pendiente de aprobar")
    end

    test "unchecking undoes the mark", ctx do
      view = open_case(ctx, ctx.leader)
      view |> element("#criterion-#{ctx.fiesta.id} button", "Marcar") |> render_click()
      view |> element("#criterion-#{ctx.fiesta.id} button", "Desmarcar") |> render_click()

      assert has_element?(view, "#criterion-#{ctx.fiesta.id} button", "Marcar")
      assert has_element?(view, "#closure-missing", "Fiesta de bienvenida")
    end

    test "a closed case shows what was demanded, frozen", ctx do
      FollowUp.close_case_by_exception!(
        ctx.follow_up,
        %{closure_reason_id: ctx.integrated.id, closure_note: "Pedido"},
        actor: ctx.admin
      )

      view = open_case(ctx, ctx.coordinator)

      assert has_element?(view, "#case-closure-criteria", "Fiesta de bienvenida")
      refute has_element?(view, "#case-criteria")
    end
  end
end
