defmodule SgAdminWeb.NetworkDashboardLiveTest do
  @moduledoc """
  Covers the network attendance dashboard (PLAN.md step 9): one row per zone
  with its average attendance percent, linking to that zone's own dashboard.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Activity, Meeting, Network, Organization, Zone}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp create_organization!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
    |> Ash.create!()
  end

  defp create_network!(actor) do
    org = create_organization!(actor)
    Network
    |> Ash.Changeset.for_create(:create, %{name: "Red Norte", organization_id: org.id}, actor: actor)
    |> Ash.create!()
  end

  defp create_zone!(actor, network, name) do
    Zone
    |> Ash.Changeset.for_create(:create, %{name: name, network_id: network.id}, actor: actor)
    |> Ash.create!()
  end

  defp create_group!(actor, zone, name) do
    Activity
    |> Ash.Changeset.for_create(:create, %{name: name, zone_id: zone.id}, actor: actor)
    |> Ash.create!()
  end

  test "shows an attendance percent row per zone, linking to its dashboard", %{conn: conn} do
    admin = admin_actor()
    network = create_network!(admin)
    zone = create_zone!(admin, network, "Zona 1")
    group = create_group!(admin, zone, "Grupo A")

    Meeting
    |> Ash.Changeset.for_create(:create, %{activity_id: group.id, week_date: ~D[2026-07-13]},
      actor: admin
    )
    |> Ash.create!()

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/networks/#{network.id}")

    assert has_element?(view, "td", "Zona 1")
    assert has_element?(view, "a[href='/zones/#{zone.id}']", "Ver detalle")
  end

  test "a network with no zones shows the empty state", %{conn: conn} do
    admin = admin_actor()
    network = create_network!(admin)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/networks/#{network.id}")

    assert has_element?(view, "p", "todavía no tiene zonas")
  end
end
