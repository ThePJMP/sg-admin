defmodule SgAdminWeb.EventDashboardLiveTest do
  @moduledoc """
  Covers the event attendance dashboard: summary tiles and the
  member-by-week table render, scoped to one event's `Meeting`s, and read
  access is open to any authenticated actor per the existing
  `Group`/`Membership` read policies.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Event, Group, GroupType, Meeting, Membership, Organization}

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

    Group
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, organization_id: org.id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp create_member!(actor, group, name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(:create, %{profile_id: profile.id, group_id: group.id}, actor: actor)
    |> Ash.create!()
  end

  defp create_group_type!(actor, org_id, name) do
    GroupType
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org_id}, actor: actor)
    |> Ash.create!()
  end

  defp create_tracked_event!(actor, group) do
    group_type = create_group_type!(actor, group.organization_id, "Mentoria")

    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        group_id: group.id,
        is_recurring?: false,
        title: "Retiro",
        date: ~D[2026-07-13],
        tracks_attendance?: true,
        reporting_group_type_id: group_type.id
      },
      actor: actor
    )
    |> Ash.create!()
  end

  test "shows summary tiles and a row per active member", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    event = create_tracked_event!(admin, group)
    ana = create_member!(admin, group, "Ana")

    meeting =
      Meeting
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, event_id: event.id, week_date: ~D[2026-07-13]},
        actor: admin
      )
      |> Ash.create!()

    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(meeting_id == ^meeting.id and profile_id == ^ana.profile_id)
      |> Ash.read!(actor: admin)

    attendance
    |> Ash.Changeset.for_update(:update, %{status: :present}, actor: admin)
    |> Ash.update!()

    reader = Ash.Seed.seed!(User, %{email: "reader-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Lector", user_id: reader.id})

    {:ok, view, _html} =
      conn
      |> log_in_user(reader)
      |> live(~p"/events/#{event.id}/dashboard")

    assert has_element?(view, "td", "Ana")
    assert has_element?(view, "*", "100.0%")
  end

  test "an event with no members shows the empty state", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    event = create_tracked_event!(admin, group)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/events/#{event.id}/dashboard")

    assert has_element?(view, "p", "todavía no tiene miembros")
  end

  test "a group with two tracked events gets independent reports" do
    admin = admin_actor()
    group = create_group!(admin)
    group_type = create_group_type!(admin, group.organization_id, "Mentoria")

    event_a =
      Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          group_id: group.id,
          is_recurring?: false,
          title: "Culto",
          date: ~D[2026-07-13],
          tracks_attendance?: true,
          reporting_group_type_id: group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    event_b =
      Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          group_id: group.id,
          is_recurring?: false,
          title: "Oración",
          date: ~D[2026-07-14],
          tracks_attendance?: true,
          reporting_group_type_id: group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    ana = create_member!(admin, group, "Ana")

    meeting_a =
      Meeting
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, event_id: event_a.id, week_date: ~D[2026-07-13]},
        actor: admin
      )
      |> Ash.create!()

    [attendance_a] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(meeting_id == ^meeting_a.id and profile_id == ^ana.profile_id)
      |> Ash.read!(actor: admin)

    attendance_a
    |> Ash.Changeset.for_update(:update, %{status: :present}, actor: admin)
    |> Ash.update!()

    report_a = SgAdmin.Groups.EventAttendanceReport.by_member(event_a, admin)
    report_b = SgAdmin.Groups.EventAttendanceReport.by_member(event_b, admin)

    assert report_a.average_percent == 100.0
    assert report_b.average_percent == nil
  end
end
