defmodule SgAdminWeb.GroupDashboardLiveTest do
  @moduledoc """
  Covers the group attendance dashboard: summary tiles and the member-by-week
  table render, and read access is open to any authenticated actor per the
  existing `Activity`/`Membership` read policies.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Activity, Meeting, Membership, Network, Organization, Zone}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp create_group!(actor, name \\ "Grupo A") do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
      |> Ash.create!()

    network =
      Network
      |> Ash.Changeset.for_create(:create, %{name: "Red Norte", organization_id: org.id}, actor: actor)
      |> Ash.create!()

    zone =
      Zone
      |> Ash.Changeset.for_create(:create, %{name: "Zona 1", network_id: network.id}, actor: actor)
      |> Ash.create!()

    Activity
    |> Ash.Changeset.for_create(:create, %{name: name, zone_id: zone.id}, actor: actor)
    |> Ash.create!()
  end

  defp create_member!(actor, activity, name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(:create, %{profile_id: profile.id, activity_id: activity.id}, actor: actor)
    |> Ash.create!()
  end

  test "shows summary tiles and a row per active member", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    ana = create_member!(admin, group, "Ana")

    meeting =
      Meeting
      |> Ash.Changeset.for_create(:create, %{activity_id: group.id, week_date: ~D[2026-07-13]}, actor: admin)
      |> Ash.create!()

    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(meeting_id == ^meeting.id and membership_id == ^ana.id)
      |> Ash.read!(actor: admin)

    attendance
    |> Ash.Changeset.for_update(:update, %{status: :present}, actor: admin)
    |> Ash.update!()

    reader = Ash.Seed.seed!(User, %{email: "reader-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Lector", user_id: reader.id})

    {:ok, view, _html} =
      conn
      |> log_in_user(reader)
      |> live(~p"/groups/#{group.id}/dashboard")

    assert has_element?(view, "td", "Ana")
    assert has_element?(view, "*", "100.0%")
  end

  test "a group with no members shows the empty state", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/groups/#{group.id}/dashboard")

    assert has_element?(view, "p", "todavía no tiene miembros")
  end
end
