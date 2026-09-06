defmodule SgAdminWeb.AdminTitlesLiveTest do
  @moduledoc """
  Covers admin-only management of `Title`s (transversal church offices) for
  a single `Organization` at `/admin/titles/organization/:organization_id`.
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

  test "a non-admin is redirected away", %{conn: conn} do
    admin = admin_actor()
    user = regular_user()
    org = create_organization!(admin)

    assert {:error, {:redirect, %{to: "/"}}} =
             conn
             |> log_in_user(user)
             |> live(~p"/admin/titles/organization/#{org.id}")
  end

  test "an admin can create a title and delete it", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/titles/organization/#{org.id}")

    assert has_element?(view, "p", "Sin cargos todavía")

    view
    |> form("form[phx-submit='create_title']", %{"name" => "Anciano"})
    |> render_submit()

    assert has_element?(view, "a", "Anciano")

    [title] =
      Title
      |> Ash.Query.filter(organization_id == ^org.id)
      |> Ash.read!(actor: admin)

    view
    |> element("button[phx-click='destroy_title'][phx-value-id='#{title.id}']")
    |> render_click()

    refute has_element?(view, "a", "Anciano")
    assert has_element?(view, "p", "Sin cargos todavía")
  end
end
