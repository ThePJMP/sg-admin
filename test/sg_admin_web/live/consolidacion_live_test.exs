defmodule SgAdminWeb.ConsolidacionLiveTest do
  @moduledoc """
  Tablero de consolidación (`design_handoff_asistencia` ETAPA_9.md §5a) y la
  configuración de etapas en `/admin/consolidacion`: el tablero muestra solo
  personas del subárbol del actor, avanzar deja la fila `:stage_change`, los
  filtros Míos/Sin responsable leen `follow_up_owner_id`, y "+ persona" crea
  un invitado ya en la primera etapa.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  require Ash.Query

  alias SgAdmin.{Accounts, Groups}
  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Activity, Group, Membership, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp create_group!(actor, name) do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
      |> Ash.create!()

    Group
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org.id}, actor: actor)
    |> Ash.create!()
  end

  defp add_member!(actor, group, profile, role \\ :member) do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: profile.id, group_id: group.id, role: role},
      actor: actor
    )
    |> Ash.create!()
  end

  defp leader_of!(admin, group) do
    user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Lider Uno", user_id: user.id})
    add_member!(admin, group, profile, :leader)
    {user, profile}
  end

  defp stages!(admin, group, names) do
    Enum.map(names, fn name ->
      Groups.create_consolidation_stage!(%{name: name, organization_id: group.organization_id},
        actor: admin
      )
    end)
  end

  defp in_stage!(admin, group, name, stage) do
    profile = Ash.Seed.seed!(Profile, %{name: name, consolidation_stage_id: stage.id})
    add_member!(admin, group, profile)
    profile
  end

  test "the board shows only people in the actor's network, by stage", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    other = create_group!(admin, "Otra red")
    {leader, _} = leader_of!(admin, group)
    [first, second] = stages!(admin, group, ["Primera visita", "Discipulado"])

    in_stage!(admin, group, "Ana Visita", first)
    in_stage!(admin, group, "Beto Avanzado", second)
    in_stage!(admin, other, "Carla Ajena", first)
    add_member!(admin, group, Ash.Seed.seed!(Profile, %{name: "Dani Establecido"}))

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/consolidacion")

    assert has_element?(view, "#stage-column-#{first.id}", "Ana Visita")
    assert has_element?(view, "#stage-column-#{second.id}", "Beto Avanzado")
    refute has_element?(view, "article", "Carla Ajena")
    refute has_element?(view, "article", "Dani Establecido")
  end

  test "advancing a card moves the person and logs it in their timeline", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    {leader, _} = leader_of!(admin, group)
    [first, second] = stages!(admin, group, ["Primera visita", "Discipulado"])
    profile = in_stage!(admin, group, "Ana Visita", first)

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/consolidacion")

    view |> element("#card-#{profile.id} button", "Avanzar") |> render_click()

    assert has_element?(view, "#stage-column-#{second.id}", "Ana Visita")
    assert Ash.get!(Profile, profile.id, authorize?: false).consolidation_stage_id == second.id

    assert Activity
           |> Ash.Query.filter(profile_id == ^profile.id and kind == :stage_change)
           |> Ash.exists?(authorize?: false)
  end

  test "Míos and Sin responsable filter by follow-up owner", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    {leader, leader_profile} = leader_of!(admin, group)
    [first] = stages!(admin, group, ["Primera visita"])
    mine = in_stage!(admin, group, "Ana Mía", first)
    in_stage!(admin, group, "Beto Suelto", first)

    Accounts.assign_follow_up_owner!(mine, %{follow_up_owner_id: leader_profile.id},
      actor: leader
    )

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/consolidacion?filtro=mios")
    assert has_element?(view, "article", "Ana Mía")
    refute has_element?(view, "article", "Beto Suelto")

    {:ok, view, _html} =
      conn |> log_in_user(leader) |> live(~p"/consolidacion?filtro=sin_responsable")

    refute has_element?(view, "article", "Ana Mía")
    assert has_element?(view, "article", "Beto Suelto")
  end

  test "+ persona adds a guest to the chosen group in the first stage", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    {leader, _} = leader_of!(admin, group)
    [first, _] = stages!(admin, group, ["Primera visita", "Discipulado"])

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

  test "without stages the board points to the admin configuration", %{conn: conn} do
    admin = admin_actor()
    create_group!(admin, "Los Olivos")

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/consolidacion")
    assert html =~ "Todavía no hay etapas de consolidación"
  end

  test "an admin creates and reorders stages", %{conn: conn} do
    admin = admin_actor()
    # The page works on `current_organization!` (single-org pilot), so the
    # stages must live there rather than in the helper's own org.
    group = %{organization_id: Groups.current_organization!(authorize?: false).id}
    [_first, second] = stages!(admin, group, ["Primera visita", "Discipulado"])

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/consolidacion")

    view |> element("button", "Nueva etapa") |> render_click()
    view |> form("#new-consolidation-stage", %{name: "Bautismo"}) |> render_submit()

    view
    |> element("#stage-#{second.id} button[phx-value-dir='up']")
    |> render_click()

    assert ["Discipulado", "Primera visita", "Bautismo"] =
             Groups.list_consolidation_stages!(actor: admin) |> Enum.map(& &1.name)
  end

  test "the profile selector moves the stage and Personas filters by it", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    {leader, _} = leader_of!(admin, group)
    [first, _second] = stages!(admin, group, ["Primera visita", "Discipulado"])
    profile = Ash.Seed.seed!(Profile, %{name: "Ana Visita"})
    add_member!(admin, group, profile)

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/profiles/#{profile.id}")

    view
    |> form("#consolidation-stage-form", %{stage_id: first.id})
    |> render_change()

    assert Ash.get!(Profile, profile.id, authorize?: false).consolidation_stage_id == first.id
    assert has_element?(view, "*", "Consolidación: fuera del embudo → Primera visita")

    {:ok, _view, html} = conn |> log_in_user(leader) |> live(~p"/personas?filtro=consolidacion")
    assert html =~ "Ana Visita"

    {:ok, _view, html} =
      conn |> log_in_user(leader) |> live(~p"/personas?filtro=sin_responsable")

    assert html =~ "Ana Visita"
  end
end
