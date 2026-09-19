defmodule SgAdminWeb.AdminTitleLiveTest do
  @moduledoc """
  Covers the admin-only `Title` detail view at `/admin/cargos/:id` and its
  alta at `/admin/cargos/nuevo`: creating and renaming a title, granting it
  to a `Profile` (org-wide or scoped to a `Group`), revoking an existing
  grant, and the destructive zone (archive/unarchive/delete).
  """
  use SgAdminWeb.ConnCase, async: true

  require Ash.Query

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, Organization, ProfileTitle, Title}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp regular_user do
    user = Ash.Seed.seed!(User, %{email: "user-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Regular", user_id: user.id})
    user
  end

  defp create_organization!(actor, name \\ "Test Organization") do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: name}, actor: actor)
    |> Ash.create!()
  end

  defp create_title!(actor, org_id, name \\ "Anciano") do
    Title
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org_id}, actor: actor)
    |> Ash.create!()
  end

  defp create_group!(actor, org_id, name) do
    Group
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org_id}, actor: actor)
    |> Ash.create!()
  end

  defp create_profile!(name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})
  end

  test "a non-admin is redirected away", %{conn: conn} do
    admin = admin_actor()
    user = regular_user()
    org = create_organization!(admin)
    title = create_title!(admin, org.id)

    assert {:error, {:redirect, %{to: "/"}}} =
             conn
             |> log_in_user(user)
             |> live(~p"/admin/cargos/#{title.id}")
  end

  test "an admin can create a title from the alta page", %{conn: conn} do
    admin = admin_actor()
    create_organization!(admin)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/cargos/nuevo")

    {:error, {:live_redirect, %{to: to}}} =
      view
      |> form("#title-form", %{"name" => "Tesorero"})
      |> render_submit()

    title = Ash.read_one!(Ash.Query.filter(Title, name == "Tesorero"))
    assert to == ~p"/admin/cargos/#{title.id}"
  end

  test "an admin can rename a title", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    title = create_title!(admin, org.id, "Diacono")

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/cargos/#{title.id}")

    view |> element("button", "Editar") |> render_click()

    view
    |> form("form[phx-submit='save']", %{"name" => "Diácono"})
    |> render_submit()

    assert has_element?(view, "h1", "Diácono")
    assert Ash.get!(Title, title.id, actor: admin).name == "Diácono"
  end

  test "an admin can grant a title to a profile at the organization level and revoke it", %{
    conn: conn
  } do
    admin = admin_actor()
    org = create_organization!(admin)
    title = create_title!(admin, org.id)
    profile = create_profile!("Ana")

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/cargos/#{title.id}")

    assert has_element?(view, "p", "Nadie tiene este cargo todavía")

    view
    |> form("form[phx-submit='grant']", %{"profile_id" => profile.id})
    |> render_submit()

    assert has_element?(view, "li", "Ana")
    assert has_element?(view, "*", "toda la organización")

    [grant] =
      ProfileTitle
      |> Ash.Query.filter(profile_id == ^profile.id and title_id == ^title.id)
      |> Ash.read!(actor: admin)

    assert grant.scope_group_id == nil

    view
    |> element("button[phx-click='revoke'][phx-value-id='#{grant.id}']")
    |> render_click()

    assert has_element?(view, "p", "Nadie tiene este cargo todavía")
    assert Ash.get!(ProfileTitle, grant.id, actor: admin, not_found_error?: false) == nil
  end

  test "an admin can grant a title scoped to a specific group", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    title = create_title!(admin, org.id)
    group = create_group!(admin, org.id, "Red Norte")
    profile = create_profile!("Beto")

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/cargos/#{title.id}")

    view
    |> form("form[phx-submit='grant']", %{
      "profile_id" => profile.id,
      "scope_group_id" => group.id
    })
    |> render_submit()

    assert has_element?(view, "li", "Beto")
    assert has_element?(view, "*", "Red Norte")

    [grant] =
      ProfileTitle
      |> Ash.Query.filter(profile_id == ^profile.id and title_id == ^title.id)
      |> Ash.read!(actor: admin)

    assert grant.scope_group_id == group.id
  end

  test "an admin can archive and restore a title", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    title = create_title!(admin, org.id)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/cargos/#{title.id}")

    view |> element("button[phx-value-which='archive']") |> render_click()

    {:error, {:live_redirect, %{to: to}}} =
      view
      |> element("button[phx-click='archive']")
      |> render_click()

    assert to == ~p"/admin/cargos"
    assert Ash.get!(Title, title.id, actor: admin, action: :all_including_archived).archived_at

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/cargos/#{title.id}")

    view |> element("button[phx-click='unarchive']") |> render_click()

    refute Ash.get!(Title, title.id, actor: admin).archived_at
  end

  test "deleting a title permanently revokes all of its grants", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    title = create_title!(admin, org.id)
    profile = create_profile!("Carla")

    grant =
      ProfileTitle
      |> Ash.Changeset.for_create(
        :create,
        %{profile_id: profile.id, title_id: title.id},
        actor: admin
      )
      |> Ash.create!()

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/cargos/#{title.id}")

    view |> element("button[phx-value-which='delete']") |> render_click()

    view
    |> form("form[phx-change='dialog_type']", %{"confirmation" => title.name})
    |> render_change()

    {:error, {:live_redirect, %{to: to}}} =
      view
      |> element("button[phx-click='delete']")
      |> render_click()

    assert to == ~p"/admin/cargos"

    assert Ash.get!(Title, title.id,
             actor: admin,
             action: :all_including_archived,
             not_found_error?: false
           ) == nil

    assert Ash.get!(ProfileTitle, grant.id, actor: admin, not_found_error?: false) == nil
  end
end
