defmodule SgAdminWeb.AdminGroupLiveTest do
  @moduledoc """
  `/admin/groups/:id` (`design_handoff_admin` §§ "Detalle de grupo" y "5b"):
  edit name/type/red, the Responsables read-out, per-row role assignment,
  add/remove members, and the destructive zone.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, GroupType, Membership, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp org!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
    |> Ash.create!()
  end

  defp type!(actor, org, name) do
    GroupType
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, organization_id: org.id, allow_root?: true},
      actor: actor
    )
    |> Ash.create!()
  end

  defp group!(actor, org, name, opts \\ []) do
    Group
    |> Ash.Changeset.for_create(
      :create,
      %{
        name: name,
        organization_id: org.id,
        group_type_id: Keyword.get(opts, :group_type_id),
        parent_id: Keyword.get(opts, :parent_id)
      },
      actor: actor
    )
    |> Ash.create!()
  end

  defp person!(actor, name) do
    Profile
    |> Ash.Changeset.for_create(
      :create_roster_member,
      %{first_name: name, paternal_last_name: "X"},
      actor: actor
    )
    |> Ash.create!()
  end

  defp member!(actor, group, profile, role \\ :member) do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: profile.id, group_id: group.id, role: role},
      actor: actor
    )
    |> Ash.create!()
  end

  test "renders the group with its responsables and members", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Célula")
    group = group!(admin, org, "Célula Centro", group_type_id: type.id)
    leader = person!(admin, "Marcela")
    member = person!(admin, "Sofía")
    member!(admin, group, leader, :leader)
    member!(admin, group, member)

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/admin/groups/#{group.id}")

    assert html =~ "Célula Centro"
    assert html =~ "Responsables"
    assert html =~ "Marcela"
    assert html =~ "Sofía"
    # a leader without a user account can't take attendance
    assert html =~ "Sin cuenta: no puede registrar"
  end

  test "Responsables shows several people per role and empty roles", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    group = group!(admin, org, "Grupo A")
    member!(admin, group, person!(admin, "Ana"), :leader)
    member!(admin, group, person!(admin, "Bea"), :leader)

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/admin/groups/#{group.id}")

    assert html =~ "Ana"
    assert html =~ "Bea"
    # coordinator role has nobody
    assert html =~ "Sin asignar"
  end

  test "saving updates name and type", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type_a = type!(admin, org, "Célula")
    type_b = type!(admin, org, "Discipulado")
    group = group!(admin, org, "Grupo A", group_type_id: type_a.id)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/groups/#{group.id}")

    view
    |> form("#group-form", %{"name" => "Grupo Renombrado", "group_type_id" => type_b.id})
    |> render_submit()

    reloaded = Ash.get!(Group, group.id, actor: admin)
    assert reloaded.name == "Grupo Renombrado"
    assert reloaded.group_type_id == type_b.id
  end

  test "setting a row's role does not touch the other rows", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    group = group!(admin, org, "Grupo A")
    keep = person!(admin, "Sigue Líder")
    promote = person!(admin, "Nueva Líder")
    keep_m = member!(admin, group, keep, :leader)
    promote_m = member!(admin, group, promote)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/groups/#{group.id}")

    view
    |> element("#role-#{promote_m.id}")
    |> render_change(%{"role" => "leader"})

    assert Ash.get!(Membership, promote_m.id, actor: admin).role == :leader
    # the existing leader stays a leader — a group can have several
    assert Ash.get!(Membership, keep_m.id, actor: admin).role == :leader
  end

  test "Dentro de shows the container and moves the group", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    home = group!(admin, org, "Red Norte")
    other = group!(admin, org, "Red Sur")
    group = group!(admin, org, "Célula 1", parent_id: home.id)

    {:ok, view, html} = conn |> log_in_user(admin) |> live(~p"/admin/groups/#{group.id}")

    assert html =~ "Dentro de"
    assert html =~ "Red Norte"

    view |> element("button[phx-click='toggle_move']") |> render_click()

    view
    |> form("form[phx-submit='move']", %{"parent_id" => other.id})
    |> render_submit()

    assert Ash.get!(Group, group.id, actor: admin).parent_id == other.id
  end

  test "Dentro de can move a group up to the organization", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    home = group!(admin, org, "Red Norte")
    group = group!(admin, org, "Célula 1", parent_id: home.id)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/groups/#{group.id}")

    view |> element("button[phx-click='toggle_move']") |> render_click()

    view
    |> form("form[phx-submit='move']", %{"parent_id" => ""})
    |> render_submit()

    assert Ash.get!(Group, group.id, actor: admin).parent_id == nil
  end

  test "removing a member deactivates the membership after in-row confirmation", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    group = group!(admin, org, "Grupo A")
    p = person!(admin, "Persona")
    m = member!(admin, group, p)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/groups/#{group.id}")

    view
    |> element("button[phx-click='ask_remove'][phx-value-id='#{m.id}']")
    |> render_click()

    assert Ash.get!(Membership, m.id, actor: admin).active

    html =
      view
      |> element("button[phx-click='do_remove'][phx-value-id='#{m.id}']")
      |> render_click()

    refute Ash.get!(Membership, m.id, actor: admin).active
    assert html =~ "salió del grupo"
  end

  test "the add-people modal searches the catalog ignoring accents and case", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    group = group!(admin, org, "Grupo A")
    _outside = person!(admin, "María González")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/groups/#{group.id}")

    view |> element("button[phx-click='open_add_modal']") |> render_click()

    html =
      view
      |> form("form[phx-change='add_search']", %{"q" => "maria"})
      |> render_change()

    assert html =~ "María González"
  end

  test "adding from the modal creates an active membership and flags the row", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    group = group!(admin, org, "Grupo A")
    person = person!(admin, "Nuevo Miembro")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/groups/#{group.id}")

    view |> element("button[phx-click='open_add_modal']") |> render_click()

    view
    |> form("form[phx-change='add_search']", %{"q" => "Nuevo"})
    |> render_change()

    view
    |> element("button[phx-click='toggle_add_select'][phx-value-id='#{person.id}']")
    |> render_click()

    html =
      view
      |> element("button[phx-click='confirm_add']")
      |> render_click()

    assert html =~ "Recién añadida"
    assert html =~ "1 persona se añadió al grupo"

    membership =
      Membership
      |> Ash.Query.filter(group_id == ^group.id and profile_id == ^person.id)
      |> Ash.read_one!(actor: admin)

    assert membership.active
  end

  test "an admin can add someone as a guest", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    group = group!(admin, org, "Grupo Visitas")
    person = person!(admin, "Persona Visitante")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/groups/#{group.id}")

    view |> element("button[phx-click='open_add_modal']") |> render_click()
    view |> element("button[phx-click='set_add_kind'][phx-value-kind='guest']") |> render_click()

    view |> form("form[phx-change='add_search']", %{"q" => "Visitante"}) |> render_change()

    view
    |> element("button[phx-click='toggle_add_select'][phx-value-id='#{person.id}']")
    |> render_click()

    view |> element("button[phx-click='confirm_add']") |> render_click()

    membership =
      Membership
      |> Ash.Query.filter(group_id == ^group.id and profile_id == ^person.id)
      |> Ash.read_one!(actor: admin)

    assert membership.kind == :guest
  end

  test "adding someone who is already in another group of an exclusive type moves them", %{
    conn: conn
  } do
    admin = admin_actor()
    org = org!(admin)

    type =
      admin |> type!(org, "Célula") |> then(&SgAdmin.GroupFixtures.make_exclusive!(admin, &1))

    origin = group!(admin, org, "Grupo Origen", group_type_id: type.id)
    target = group!(admin, org, "Grupo Destino", group_type_id: type.id)
    person = person!(admin, "Persona Móvil")
    origin_m = member!(admin, origin, person)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/groups/#{target.id}")

    view |> element("button[phx-click='open_add_modal']") |> render_click()

    view
    |> form("form[phx-change='add_search']", %{"q" => "Persona"})
    |> render_change()

    view
    |> element("button[phx-click='toggle_add_select'][phx-value-id='#{person.id}']")
    |> render_click()

    view |> element("button[phx-click='confirm_add']") |> render_click()

    refute Ash.get!(Membership, origin_m.id, actor: admin).active

    target_m =
      Membership
      |> Ash.Query.filter(group_id == ^target.id and profile_id == ^person.id)
      |> Ash.read_one!(actor: admin)

    assert target_m.active
  end

  test "creating a new person from the modal only offered when search is empty", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    group = group!(admin, org, "Grupo A")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/groups/#{group.id}")

    view |> element("button[phx-click='open_add_modal']") |> render_click()

    html =
      view
      |> form("form[phx-change='add_search']", %{"q" => "Ruth Palacios"})
      |> render_change()

    assert html =~ "Crear persona nueva con ese nombre"

    view |> element("button[phx-click='add_create_new']") |> render_click()

    html =
      view
      |> element("button[phx-click='confirm_add']")
      |> render_click()

    assert html =~ "Ruth Palacios"

    created = Ash.read!(Profile, actor: admin) |> Enum.find(&(&1.name == "Ruth Palacios"))
    assert created

    membership =
      Membership
      |> Ash.Query.filter(group_id == ^group.id and profile_id == ^created.id)
      |> Ash.read_one!(actor: admin)

    assert membership.active
  end

  test "archiving from the destructive zone returns to the list", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    group = group!(admin, org, "Grupo A")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/groups/#{group.id}")

    render_click(view, "dialog_open", %{"which" => "archive"})
    assert {:error, {:live_redirect, %{to: "/admin/groups"}}} = render_click(view, "archive")

    assert Ash.get!(Group, group.id, actor: admin, not_found_error?: false) == nil
  end

  test "permanent delete stays inert until the exact name is typed", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    group = group!(admin, org, "Célula Bosques")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/groups/#{group.id}")

    render_click(view, "dialog_open", %{"which" => "delete"})
    refute has_element?(view, "button[phx-click='delete']")

    view
    |> form("form[phx-change='dialog_type']", %{"confirmation" => "Célula Equivocada"})
    |> render_change()

    refute has_element?(view, "button[phx-click='delete']")

    view
    |> form("form[phx-change='dialog_type']", %{"confirmation" => "Célula Bosques"})
    |> render_change()

    assert {:error, {:live_redirect, %{to: "/admin/groups"}}} = render_click(view, "delete")

    assert Ash.get!(Group, group.id,
             actor: admin,
             action: :all_including_archived,
             not_found_error?: false
           ) == nil
  end
end
