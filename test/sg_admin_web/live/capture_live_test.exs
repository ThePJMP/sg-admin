defmodule SgAdminWeb.CaptureLiveTest do
  @moduledoc """
  Captura en la celebración (`design_handoff_asistencia/ETAPA_10.md` §6a):
  solo el equipo de la ruta (y admins), dedupe antes de crear, el caso nace
  sin responsable y el capturista puede deshacer lo suyo.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import SgAdmin.FollowUpFixtures
  require Ash.Query

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.FollowUpCase

  setup do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    %{track: track} = track!(admin, group.organization_id)
    {capture, _} = team_user!(admin, track, :capture, "Capturista")
    %{admin: admin, group: group, track: track, capture: capture}
  end

  defp cases_of(name) do
    [profile] = Profile |> Ash.Query.filter(name == ^name) |> Ash.read!(authorize?: false)
    {profile, FollowUp.list_follow_up_cases_for_profile!(profile.id, authorize?: false)}
  end

  test "someone outside every track team goes back to the board", ctx do
    {leader, _} = leader_of!(ctx.admin, ctx.group)

    assert {:error, {:live_redirect, %{to: "/consolidation"}}} =
             build_conn() |> log_in_user(leader) |> live(~p"/consolidation/capture")
  end

  test "a track without stages is not offered for capture", ctx do
    %{track: empty} = track!(ctx.admin, ctx.group.organization_id, stages: [])

    team_member!(
      ctx.admin,
      empty,
      hd(
        Profile
        |> Ash.read!(authorize?: false)
        |> Enum.filter(&(&1.user_id && &1.name == "Capturista"))
      ),
      :capture
    )

    {:ok, _view, html} =
      build_conn() |> log_in_user(ctx.capture) |> live(~p"/consolidation/capture")

    refute html =~ empty.name
  end

  test "capturing creates the person and an unassigned case with its origin", ctx do
    {_, leader_profile} = leader_of!(ctx.admin, ctx.group)

    event =
      Ash.Seed.seed!(SgAdmin.Groups.Event, %{
        organization_id: ctx.group.organization_id,
        title: "Celebración dominical",
        is_recurring?: false
      })

    {:ok, view, _html} =
      build_conn() |> log_in_user(ctx.capture) |> live(~p"/consolidation/capture")

    view
    |> form("#capture-form", %{
      capture: %{
        first_name: "Eva",
        paternal_last_name: "Nueva",
        phone: "55 1234 5678",
        source_event_id: event.id,
        source_note: "Vino con su hermana",
        decided_on: "2026-09-27",
        suggested_owner_id: leader_profile.id
      }
    })
    |> render_submit()

    {profile, [follow_up]} = cases_of("Eva Nueva")
    assert follow_up.track_id == ctx.track.id
    assert is_nil(follow_up.owner_id)
    assert follow_up.suggested_owner_id == leader_profile.id
    assert follow_up.source_event_id == event.id
    assert follow_up.source_note == "Vino con su hermana"
    assert follow_up.opened_at == ~U[2026-09-27 17:00:00.000000Z]
    assert profile.phone =~ "5512345678"
    assert has_element?(view, "#recent-captures", "Eva Nueva")
  end

  test "the capture records the source chosen from the track's catalog", ctx do
    source =
      FollowUp.create_case_source!(%{track_id: ctx.track.id, name: "Tarjeta de visita"},
        actor: ctx.admin
      )

    {:ok, view, html} =
      build_conn() |> log_in_user(ctx.capture) |> live(~p"/consolidation/capture")

    assert html =~ "Tarjeta de visita"

    view
    |> form("#capture-form", %{
      capture: %{first_name: "Fer", paternal_last_name: "Fuente", source_id: source.id}
    })
    |> render_submit()

    {_, [follow_up]} = cases_of("Fer Fuente")
    assert follow_up.source_id == source.id
  end

  test "without sources the field is not shown", ctx do
    {:ok, _view, html} =
      build_conn() |> log_in_user(ctx.capture) |> live(~p"/consolidation/capture")

    refute html =~ ~s(aria-label="Fuente")
  end

  test "typing a known phone or name offers the existing person, and using it reuses the profile",
       ctx do
    existing = Ash.Seed.seed!(Profile, %{name: "Beto Existente", phone: "+525598765432"})

    {:ok, view, _html} =
      build_conn() |> log_in_user(ctx.capture) |> live(~p"/consolidation/capture")

    view
    |> form("#capture-form", %{capture: %{first_name: "Beto", phone: "55 9876 5432"}})
    |> render_change()

    assert has_element?(view, "#capture-matches", "Beto Existente")
    view |> element("#capture-matches button", "Usar esta persona") |> render_click()
    assert has_element?(view, "#selected-profile", "Beto Existente")

    view
    |> form("#capture-form", %{capture: %{source_note: "Ya lo conocíamos"}})
    |> render_submit()

    assert [%{profile_id: id}] =
             FollowUp.list_follow_up_cases_for_profile!(existing.id, authorize?: false)

    assert id == existing.id

    assert 1 ==
             Profile
             |> Ash.Query.filter(name == "Beto Existente")
             |> Ash.count!(authorize?: false)

    # And it also matches by name alone.
    {:ok, view, _html} =
      build_conn() |> log_in_user(ctx.capture) |> live(~p"/consolidation/capture")

    view
    |> form("#capture-form", %{capture: %{first_name: "beto", paternal_last_name: "existente"}})
    |> render_change()

    assert has_element?(view, "#capture-matches", "Beto Existente")
  end

  test "a person who already has an open case in the track is rejected without leaving a stray profile",
       ctx do
    existing = Ash.Seed.seed!(Profile, %{name: "Carla Repetida", phone: "+525511112222"})
    open_case!(ctx.admin, ctx.track, existing)

    {:ok, view, _html} =
      build_conn() |> log_in_user(ctx.capture) |> live(~p"/consolidation/capture")

    view
    |> form("#capture-form", %{capture: %{first_name: "Carla", paternal_last_name: "Repetida"}})
    |> render_change()

    view |> element("#capture-matches button", "Usar esta persona") |> render_click()
    html = view |> form("#capture-form", %{capture: %{source_note: "x"}}) |> render_submit()

    assert html =~ "ya tiene un caso abierto en esta ruta"

    assert 1 ==
             FollowUpCase
             |> Ash.Query.filter(profile_id == ^existing.id)
             |> Ash.count!(authorize?: false)
  end

  test "the capturist can undo their own capture, but not once it has an owner", ctx do
    {:ok, view, _html} =
      build_conn() |> log_in_user(ctx.capture) |> live(~p"/consolidation/capture")

    for name <- ["Dani Deshacer", "Elisa Asignada"] do
      view
      |> form("#capture-form", %{capture: %{first_name: name, paternal_last_name: "X"}})
      |> render_submit()
    end

    {_, [undo_me]} = cases_of("Dani Deshacer X")
    {_, [assigned]} = cases_of("Elisa Asignada X")
    {_, owner} = leader_of!(ctx.admin, ctx.group)
    FollowUp.assign_case_owner!(assigned, %{owner_id: owner.id}, actor: ctx.admin)

    # The page loaded before the assignment still shows both; the server decides.
    view |> element("#recent-#{undo_me.id} button", "Deshacer") |> render_click()
    refute has_element?(view, "#recent-#{undo_me.id}")
    assert {_, []} = cases_of("Dani Deshacer X")

    assert {:error, %Ash.Error.Invalid{}} =
             FollowUp.undo_case_capture(assigned, actor: ctx.capture)
  end
end
