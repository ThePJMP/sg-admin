defmodule SgAdminWeb.AdminTitlesLiveTest do
  @moduledoc """
  Covers the Cargos table (`/admin/cargos`), `design_handoff_admin` §12.
  """
  use SgAdminWeb.ConnCase, async: true

  require Ash.Query

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Organization, Title}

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

  defp create_title!(actor, org_id, name) do
    Title
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org_id}, actor: actor)
    |> Ash.create!()
  end

  test "a non-admin is redirected away", %{conn: conn} do
    user = regular_user()

    assert {:error, {:redirect, %{to: "/"}}} =
             conn
             |> log_in_user(user)
             |> live(~p"/admin/cargos")
  end

  test "lists titles and links to their detail page", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    title = create_title!(admin, org.id, "Anciano")

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/cargos")

    assert has_element?(view, "td", "Anciano")
    assert has_element?(view, "a[href='/admin/cargos/#{title.id}']", "Abrir")
  end

  test "an admin can archive a title and restore it from the Todos segment", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    title = create_title!(admin, org.id, "Diácono")

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/cargos")

    view
    |> element("button[phx-click='toggle_archive'][phx-value-id='#{title.id}']")
    |> render_click()

    refute has_element?(view, "td", "Diácono")
    assert Ash.get!(Title, title.id, actor: admin, action: :all_including_archived).archived_at

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/cargos?filtro=todos")

    assert has_element?(view, "*", "Archivado")

    view
    |> element("button[phx-click='toggle_archive'][phx-value-id='#{title.id}']")
    |> render_click()

    assert Ash.get!(Title, title.id, actor: admin, action: :all_including_archived).archived_at ==
             nil
  end
end
