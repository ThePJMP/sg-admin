defmodule SgAdminWeb.AdminGroupsLiveTest do
  @moduledoc """
  `/admin/groups` (`design_handoff_admin` §3, PLAN.md Etapa 4): flags a
  group with no leader, renders the hierarchy as a real tree (parent
  followed by its children, in order), and archiving a network archives its
  whole subtree (Etapa 2a).
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups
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

  defp leader!(actor, group) do
    profile =
      Profile
      |> Ash.Changeset.for_create(
        :create_roster_member,
        %{first_name: "Líder", paternal_last_name: group.name},
        actor: actor
      )
      |> Ash.create!()

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: profile.id, group_id: group.id, role: :leader},
      actor: actor
    )
    |> Ash.create!()

    profile
  end

  test "flags a group with no leader and shows one that has it", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Célula")
    with_leader = group!(admin, org, "Célula Con Líder", group_type_id: type.id)
    _without_leader = group!(admin, org, "Célula Sin Líder", group_type_id: type.id)

    leader = leader!(admin, with_leader)

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/admin/groups")

    assert html =~ leader.name
    assert html =~ "Sin líder"
  end

  test "renders the hierarchy in tree order, not alphabetical (§13)", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    network = group!(admin, org, "Red Norte")
    _child = group!(admin, org, "Ala Norte", parent_id: network.id)
    _unrelated_root = group!(admin, org, "Ala Solitaria")

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/admin/groups")

    {parent_at, _} = :binary.match(html, "Red Norte")
    {child_at, _} = :binary.match(html, "Ala Norte")

    assert parent_at < child_at,
           "expected the parent 'Red Norte' to render before its child 'Ala Norte', " <>
             "even though 'Ala Norte' sorts first alphabetically"
  end

  test "searching keeps a match's ancestors visible but hides unrelated branches", %{
    conn: conn
  } do
    admin = admin_actor()
    org = org!(admin)
    network = group!(admin, org, "Red Norte")
    zone = group!(admin, org, "Zona 1", parent_id: network.id)
    cell = group!(admin, org, "Célula A", parent_id: zone.id)
    _unrelated = group!(admin, org, "Red Sur")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/groups")

    view |> form("form[phx-change='search']", %{"q" => "Célula A"}) |> render_change()

    html = render(view)
    assert html =~ cell.name
    assert html =~ zone.name
    assert html =~ network.name
    refute html =~ "Red Sur"
  end

  test "archiving a network archives its whole subtree", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    network = group!(admin, org, "Red Norte")
    _zone = group!(admin, org, "Zona 1", parent_id: network.id)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/groups")

    view
    |> element("button[phx-click='toggle_archive'][phx-value-id='#{network.id}']")
    |> render_click()

    refute has_element?(view, "td", "Red Norte")

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/admin/groups?filtro=todos")
    assert html =~ "Red Norte"
    assert html =~ "Zona 1"
    assert html =~ "Archivado"
  end

  test "unarchiving restores a group via the row action", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    group = group!(admin, org, "Célula A")
    Groups.destroy_group!(group, actor: admin)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/groups?filtro=todos")

    view
    |> element("button[phx-click='toggle_archive'][phx-value-id='#{group.id}']")
    |> render_click()

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/admin/groups")
    assert html =~ "Célula A"
  end

  test "filters by tipo (select) and by 'solo sin líder' (checkbox)", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    celula = type!(admin, org, "Célula")
    zona = type!(admin, org, "Zona")
    con_lider = group!(admin, org, "Con Líder", group_type_id: celula.id)
    _sin_lider = group!(admin, org, "Sin Líder", group_type_id: zona.id)
    leader!(admin, con_lider)

    {:ok, view, _} = conn |> log_in_user(admin) |> live(~p"/admin/groups")

    view |> form("form[phx-change='filter_type']", %{"tipo" => "Zona"}) |> render_change()

    html = render(view)
    assert html =~ "Sin Líder"
    refute html =~ "Con Líder"

    {:ok, view, _} = conn |> log_in_user(admin) |> live(~p"/admin/groups")

    view
    |> form("form[phx-change='toggle_sin_lider']", %{"sin_lider" => "on"})
    |> render_change()

    html = render(view)
    assert html =~ "Sin Líder"
    refute html =~ "Con Líder"
  end
end
