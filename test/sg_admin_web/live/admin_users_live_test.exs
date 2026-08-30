defmodule SgAdminWeb.AdminUsersLiveTest do
  @moduledoc """
  Covers PLAN.md step 8 (administración de usuarios y liderazgo): admin-only
  routes, listing users in a table (`AdminUsersLive`), and editing a
  profile's data/admin flag plus assigning/removing leadership over
  Network/Zone/Group in the per-user detail view (`AdminUserLive`).
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, Organization}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp regular_user do
    user = Ash.Seed.seed!(User, %{email: "user-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Regular", user_id: user.id})
    {user, profile}
  end

  defp create_group!(actor) do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
      |> Ash.create!()

    group =
      Group
      |> Ash.Changeset.for_create(:create, %{name: "Grupo A", organization_id: org.id, parent_id: nil}, actor: actor)
      |> Ash.create!()

    group
  end

  test "a non-admin is redirected away from /admin/users", %{conn: conn} do
    {user, _profile} = regular_user()

    assert {:error, {:redirect, %{to: "/"}}} =
             conn
             |> log_in_user(user)
             |> live(~p"/admin/users")
  end

  test "a non-admin is redirected away from /admin/users/:id", %{conn: conn} do
    {user, profile} = regular_user()

    assert {:error, {:redirect, %{to: "/"}}} =
             conn
             |> log_in_user(user)
             |> live(~p"/admin/users/#{profile.id}")
  end

  test "an admin sees users listed in the table", %{conn: conn} do
    admin = admin_actor()
    {_user, profile} = regular_user()

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/users")

    assert render_async(view) =~ profile.name
  end

  test "roster-only profiles (no linked user) are excluded from the users table", %{conn: conn} do
    admin = admin_actor()

    roster_profile =
      Profile
      |> Ash.Changeset.for_create(
        :create_roster_member,
        %{first_name: "Solo", paternal_last_name: "En El Roster"},
        actor: admin
      )
      |> Ash.create!()

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/users")

    refute render_async(view) =~ roster_profile.name
  end

  test "an admin can edit a user's profile and toggle the admin flag", %{conn: conn} do
    admin = admin_actor()
    {user, profile} = regular_user()

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/users/#{profile.id}")

    assert has_element?(view, "span", to_string(user.email))

    view
    |> element("button", "Editar")
    |> render_click()

    view
    |> form("form", %{"first_name" => "Renombrado", "paternal_last_name" => "Persona", "admin" => "on"})
    |> render_submit()

    assert has_element?(view, "h1", "Renombrado Persona")
    assert has_element?(view, "span", "admin")

    updated = Ash.get!(Profile, profile.id, actor: admin)
    assert updated.name == "Renombrado Persona"
    assert updated.admin == true
  end

  test "an admin can assign and remove leadership over a group", %{conn: conn} do
    admin = admin_actor()
    {_user, profile} = regular_user()
    group = create_group!(admin)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/users/#{profile.id}")

    checkbox_selector = "input[phx-click='toggle_leader'][phx-value-scope='group'][phx-value-id='#{group.id}']"

    refute has_element?(view, checkbox_selector <> "[checked]")

    view
    |> element(checkbox_selector)
    |> render_click()

    assert has_element?(view, checkbox_selector <> "[checked]")

    view
    |> element(checkbox_selector)
    |> render_click()

    refute has_element?(view, checkbox_selector <> "[checked]")
  end
end
