defmodule SgAdminWeb.AdminCatalogLiveTest do
  @moduledoc """
  Covers PLAN.md step 10 (CRUD de catálogo): admin-only route, create/edit/
  delete for Network, Zone, and Group, scoped to the right parent.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ExUnit.CaptureLog

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Network, Zone}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp regular_user do
    user = Ash.Seed.seed!(User, %{email: "user-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Regular", user_id: user.id})
    user
  end

  defp create_network!(actor, name \\ "Red Norte") do
    Network
    |> Ash.Changeset.for_create(:create, %{name: name}, actor: actor)
    |> Ash.create!()
  end

  defp create_zone!(actor, network, name \\ "Zona 1") do
    Zone
    |> Ash.Changeset.for_create(:create, %{name: name, network_id: network.id}, actor: actor)
    |> Ash.create!()
  end

  test "a non-admin is redirected away from /admin/catalog", %{conn: conn} do
    user = regular_user()

    assert {:error, {:redirect, %{to: "/"}}} =
             conn
             |> log_in_user(user)
             |> live(~p"/admin/catalog")
  end

  test "an admin can create a network, zone, and group", %{conn: conn} do
    admin = admin_actor()

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog")

    view
    |> form("form[phx-submit='create_network']", %{"name" => "Red Sur"})
    |> render_submit()

    assert has_element?(view, "span", "Red Sur")

    [network] = Ash.read!(Network, actor: admin)

    render_submit(view, "create_zone", %{"network_id" => network.id, "name" => "Zona Centro"})

    assert has_element?(view, "span", "Zona Centro")

    [zone] = Ash.read!(Zone, actor: admin)

    render_submit(view, "create_group", %{"zone_id" => zone.id, "name" => "Grupo Nuevo"})

    assert has_element?(view, "span", "Grupo Nuevo")
  end

  test "an admin can edit and delete a zone", %{conn: conn} do
    admin = admin_actor()
    network = create_network!(admin)
    zone = create_zone!(admin, network)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog")

    view
    |> element("button[phx-click='edit'][phx-value-scope='zone'][phx-value-id='#{zone.id}']")
    |> render_click()

    view
    |> form("form[phx-submit='save_edit']", %{"scope" => "zone", "record_id" => zone.id, "name" => "Zona Editada"})
    |> render_submit()

    assert has_element?(view, "span", "Zona Editada")

    view
    |> element("button[phx-click='delete'][phx-value-scope='zone'][phx-value-id='#{zone.id}']")
    |> render_click()

    refute has_element?(view, "span", "Zona Editada")
    assert Ash.read!(Zone, actor: admin) == []
  end

  test "deleting a network with zones is rejected by the DB foreign key, not silently dropped", %{
    conn: conn
  } do
    admin = admin_actor()
    network = create_network!(admin)
    create_zone!(admin, network)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog")

    Process.flag(:trap_exit, true)

    log =
      capture_log(fn ->
        catch_exit(
          view
          |> element("button[phx-click='delete'][phx-value-scope='network'][phx-value-id='#{network.id}']")
          |> render_click()
        )
      end)

    assert log =~ "would leave records behind"
    assert Ash.read!(Network, actor: admin) != []
  end
end
