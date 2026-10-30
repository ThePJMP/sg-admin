defmodule SgAdminWeb.GroupDashboardLiveTest do
  @moduledoc """
  Covers the group panel: cross-event KPI tiles, one summary card per
  tracked event, and the cross-event low-attendance alerts list — the
  group-scoped counterpart to `EventDashboardLiveTest`.
  """
  use SgAdminWeb.ConnCase, async: true
  require Ash.Query

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Event, Group, GroupType, Meeting, Membership, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp create_group!(actor, name \\ "Grupo A") do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
      |> Ash.create!()

    Group
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org.id}, actor: actor)
    |> Ash.create!()
  end

  defp create_member!(actor, group, name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(:create, %{profile_id: profile.id, group_id: group.id},
      actor: actor
    )
    |> Ash.create!()

    profile
  end

  defp create_tracked_event!(actor, group) do
    group_type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoria #{System.unique_integer()}", organization_id: group.organization_id},
        actor: actor
      )
      |> Ash.create!()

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

  defp mark_attendance!(actor, meeting, profile_id, status) do
    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(meeting_id == ^meeting.id and profile_id == ^profile_id)
      |> Ash.read!(actor: actor)

    attendance
    |> Ash.Changeset.for_update(:update, %{status: status}, actor: actor)
    |> Ash.update!()
  end

  test "a group with no tracked events shows the empty state", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/groups/#{group.id}/dashboard")

    assert has_element?(view, "p", "todavía no tiene eventos")
  end

  test "shows the activity logged against the group to its manager", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)

    SgAdmin.FollowUp.Activity
    |> Ash.Changeset.for_create(
      :log,
      %{kind: :note, body: "Se reúnen en casa de Ana", group_id: group.id},
      actor: admin
    )
    |> Ash.create!()

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/groups/#{group.id}/dashboard")

    assert has_element?(view, "#activity-feed li", "Se reúnen en casa de Ana")
  end

  test "shows cross-event KPIs and an event card once attendance is recorded", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    ana = create_member!(admin, group, "Ana")
    event = create_tracked_event!(admin, group)

    meeting =
      Meeting
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, event_id: event.id, week_date: ~D[2026-07-13]},
        actor: admin
      )
      |> Ash.create!()

    mark_attendance!(admin, meeting, ana.id, :present)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/groups/#{group.id}/dashboard")

    assert has_element?(view, "*", "100.0%")
    assert has_element?(view, "h2", "Retiro")
    assert has_element?(view, "a", "Ver panel completo")

    # Miembros activos KPI tile
    assert has_element?(view, "*", "1")
  end

  test "the week-by-week matrix shows each member's status per meeting", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    ana = create_member!(admin, group, "Ana")
    beto = create_member!(admin, group, "Beto")
    event = create_tracked_event!(admin, group)

    meeting =
      Meeting
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, event_id: event.id, week_date: ~D[2026-07-13]},
        actor: admin
      )
      |> Ash.create!()

    mark_attendance!(admin, meeting, ana.id, :present)
    mark_attendance!(admin, meeting, beto.id, :absent)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/groups/#{group.id}/dashboard")

    matrix = "#matrix-#{event.id}"
    assert has_element?(view, "#{matrix}-row-#{ana.id} span[data-status=present]")
    assert has_element?(view, "#{matrix}-row-#{beto.id} span[data-status=absent]")
    assert has_element?(view, matrix, "Presente")
  end

  test "surfaces a member with low attendance in the cross-event alerts list", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    ana = create_member!(admin, group, "Ana Ausente")
    event = create_tracked_event!(admin, group)

    meeting =
      Meeting
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, event_id: event.id, week_date: ~D[2026-07-13]},
        actor: admin
      )
      |> Ash.create!()

    mark_attendance!(admin, meeting, ana.id, :absent)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/groups/#{group.id}/dashboard")

    assert has_element?(view, "h2", "Alertas")
    assert has_element?(view, "li", "Ana Ausente")
    assert has_element?(view, "*", "0.0% de asistencia (bajo el 65%)")
  end

  test "a leader of more than one group sees the group switcher with a link to each", %{
    conn: conn
  } do
    admin = admin_actor()
    group_a = create_group!(admin, "Grupo A")
    group_b = create_group!(admin, "Grupo B")

    leader_user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    leader_profile = Ash.Seed.seed!(Profile, %{name: "Lider", user_id: leader_user.id})

    for group <- [group_a, group_b] do
      Membership
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, profile_id: leader_profile.id, role: :leader},
        actor: admin
      )
      |> Ash.create!()
    end

    {:ok, view, _html} =
      conn
      |> log_in_user(leader_user)
      |> live(~p"/groups/#{group_a.id}/dashboard")

    assert has_element?(
             view,
             "#group-switcher a[href='/groups/#{group_b.id}/dashboard']",
             "Grupo B"
           )
  end
end
