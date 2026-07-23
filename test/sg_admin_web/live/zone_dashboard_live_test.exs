defmodule SgAdminWeb.ZoneDashboardLiveTest do
  @moduledoc """
  Covers the zone attendance dashboard (PLAN.md step 9): the % table renders
  one row per group with the right average, and read access is open to any
  authenticated actor per the existing `Zone`/`Group` read policies.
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

  defp create_zone!(actor) do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
      |> Ash.create!()

    network =
      Network
      |> Ash.Changeset.for_create(:create, %{name: "Red Norte", organization_id: org.id}, actor: actor)
      |> Ash.create!()

    Zone
    |> Ash.Changeset.for_create(:create, %{name: "Zona 1", network_id: network.id}, actor: actor)
    |> Ash.create!()
  end

  defp create_group!(actor, zone, name) do
    Activity
    |> Ash.Changeset.for_create(:create, %{name: name, zone_id: zone.id}, actor: actor)
    |> Ash.create!()
  end

  test "shows an attendance percent row per group in the zone", %{conn: conn} do
    admin = admin_actor()
    zone = create_zone!(admin)
    group = create_group!(admin, zone, "Grupo A")

    Meeting
    |> Ash.Changeset.for_create(:create, %{activity_id: group.id, week_date: ~D[2026-07-13]},
      actor: admin
    )
    |> Ash.create!()

    reader = Ash.Seed.seed!(User, %{email: "reader-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Lector", user_id: reader.id})

    {:ok, view, _html} =
      conn
      |> log_in_user(reader)
      |> live(~p"/zones/#{zone.id}")

    assert has_element?(view, "td", "Grupo A")
    assert has_element?(view, "td", "—")
  end

  test "a zone with no groups shows the empty state", %{conn: conn} do
    admin = admin_actor()
    zone = create_zone!(admin)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/zones/#{zone.id}")

    assert has_element?(view, "p", "todavía no tiene grupos")
  end
end
