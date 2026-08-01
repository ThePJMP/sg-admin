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
  alias SgAdmin.Groups.{Event, Group, GroupType, GroupTypeNesting, Meeting, Membership, Organization}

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

  test "an organization-scoped event with no meeting yet generates one on-demand and shows nested members", %{
    conn: conn
  } do
    admin = admin_actor()
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    group_type =
      GroupType
      |> Ash.Changeset.for_create(:create, %{name: "Red", organization_id: org.id, allow_root?: true}, actor: admin)
      |> Ash.create!()

    group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Red 1", organization_id: org.id, group_type_id: group_type.id},
        actor: admin
      )
      |> Ash.create!()

    _ana = create_member!(admin, group, "Ana")

    event =
      Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          organization_id: org.id,
          is_recurring?: false,
          title: "Reunión de Redes",
          date: Date.utc_today(),
          tracks_attendance?: true,
          reporting_group_type_id: group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/events/#{event.id}/dashboard")

    assert has_element?(view, "td", "Ana")
    refute has_element?(view, "p", "todavía no tiene miembros")
  end

  test "an organization-scoped event with multiple contributing groups shows a per-group breakdown", %{conn: conn} do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    group_type =
      GroupType
      |> Ash.Changeset.for_create(:create, %{name: "Red", organization_id: org.id, allow_root?: true}, actor: admin)
      |> Ash.create!()

    red_1 =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Red 1", organization_id: org.id, group_type_id: group_type.id},
        actor: admin
      )
      |> Ash.create!()

    red_2 =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Red 2", organization_id: org.id, group_type_id: group_type.id},
        actor: admin
      )
      |> Ash.create!()

    _ana = create_member!(admin, red_1, "Ana")
    _beto = create_member!(admin, red_2, "Beto")

    event =
      Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          organization_id: org.id,
          is_recurring?: false,
          title: "Reunión de Redes",
          date: Date.utc_today(),
          tracks_attendance?: true,
          reporting_group_type_id: group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/events/#{event.id}/dashboard")

    assert has_element?(view, "td", "Red 1")
    assert has_element?(view, "td", "Red 2")
  end

  test "hoists the leader's own group section to the front, above nested mentorías", %{conn: conn} do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    group_type =
      GroupType
      |> Ash.Changeset.for_create(:create, %{name: "Mentoria", organization_id: org.id, allow_root?: true}, actor: admin)
      |> Ash.create!()

    GroupTypeNesting
    |> Ash.Changeset.for_create(
      :create,
      %{parent_type_id: group_type.id, child_type_id: group_type.id},
      actor: admin
    )
    |> Ash.create!()

    elba_user = Ash.Seed.seed!(User, %{email: "elba-#{System.unique_integer()}@example.com"})
    elba_profile = Ash.Seed.seed!(Profile, %{name: "Elba Martínez", user_id: elba_user.id})

    elba_group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoría de Elba Martínez", organization_id: org.id, group_type_id: group_type.id},
        actor: admin
      )
      |> Ash.create!()

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: elba_profile.id, group_id: elba_group.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    _elba_disciple = create_member!(admin, elba_group, "Discípula de Elba")

    nested_group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Mentoría de Abraham Medina",
          organization_id: org.id,
          group_type_id: group_type.id,
          parent_id: elba_group.id
        },
        actor: admin
      )
      |> Ash.create!()

    _nested_member = create_member!(admin, nested_group, "Discípulo de Abraham")

    other_root =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoría de Eduardo Uc", organization_id: org.id, group_type_id: group_type.id},
        actor: admin
      )
      |> Ash.create!()

    _other_member = create_member!(admin, other_root, "Discípulo de Eduardo")

    event =
      Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          organization_id: org.id,
          is_recurring?: false,
          title: "Celebración",
          date: Date.utc_today(),
          tracks_attendance?: true,
          reporting_group_type_id: group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    {:ok, view, html} =
      conn
      |> log_in_user(elba_user)
      |> live(~p"/events/#{event.id}/dashboard")

    assert has_element?(view, "h2", "Mentoría de Elba Martínez")
    assert has_element?(view, "td", "Discípula de Elba")
    assert has_element?(view, "td", "Discípulo de Abraham")
    assert has_element?(view, "td", "Discípulo de Eduardo")

    elba_index = :binary.match(html, "Mentoría de Elba Martínez") |> elem(0)
    nested_index = :binary.match(html, "Mentoría de Abraham Medina") |> elem(0)
    other_index = :binary.match(html, "Mentoría de Eduardo Uc") |> elem(0)

    assert elba_index < nested_index
    assert nested_index < other_index
  end

  test "a member who is both a direct disciple and a nested group's leader isn't double-counted" do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    group_type =
      GroupType
      |> Ash.Changeset.for_create(:create, %{name: "Mentoria", organization_id: org.id, allow_root?: true}, actor: admin)
      |> Ash.create!()

    GroupTypeNesting
    |> Ash.Changeset.for_create(
      :create,
      %{parent_type_id: group_type.id, child_type_id: group_type.id},
      actor: admin
    )
    |> Ash.create!()

    elba_group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoría de Elba Martínez", organization_id: org.id, group_type_id: group_type.id},
        actor: admin
      )
      |> Ash.create!()

    pablo_group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Mentoría de Pablo May",
          organization_id: org.id,
          group_type_id: group_type.id,
          parent_id: elba_group.id
        },
        actor: admin
      )
      |> Ash.create!()

    pablo_user = Ash.Seed.seed!(User, %{email: "pablo-#{System.unique_integer()}@example.com"})
    pablo_profile = Ash.Seed.seed!(Profile, %{name: "Pablo May", user_id: pablo_user.id})

    # Pablo leads his own nested mentoría...
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: pablo_profile.id, group_id: pablo_group.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    # ...and is also a direct disciple in Elba's mentoría.
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: pablo_profile.id, group_id: elba_group.id},
      actor: admin
    )
    |> Ash.create!()

    event =
      Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          organization_id: org.id,
          is_recurring?: false,
          title: "Celebración",
          date: Date.utc_today(),
          tracks_attendance?: true,
          reporting_group_type_id: group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    SgAdmin.Groups.generate_event_meeting!(event, actor: admin, authorize?: false)

    report = SgAdmin.Groups.EventAttendanceReport.by_member(event, admin)

    assert length(report.rows) == 1
    assert [%{membership: %{profile_id: profile_id}}] = report.rows
    assert profile_id == pablo_profile.id

    group_ids = report.group_tree |> flatten_group_tree() |> Enum.map(& &1.group.id)
    pablo_appearances = Enum.count(group_ids, &(&1 in [elba_group.id, pablo_group.id]))
    assert pablo_appearances == 2
  end

  defp flatten_group_tree(tree), do: Enum.flat_map(tree, &[&1 | flatten_group_tree(&1.children)])

  test "a sub-leader can mark their own attendance even when the row's recorded source group is their parent's" do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    group_type =
      GroupType
      |> Ash.Changeset.for_create(:create, %{name: "Mentoria", organization_id: org.id, allow_root?: true}, actor: admin)
      |> Ash.create!()

    GroupTypeNesting
    |> Ash.Changeset.for_create(
      :create,
      %{parent_type_id: group_type.id, child_type_id: group_type.id},
      actor: admin
    )
    |> Ash.create!()

    elba_group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoría de Elba Martínez", organization_id: org.id, group_type_id: group_type.id},
        actor: admin
      )
      |> Ash.create!()

    pablo_group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Mentoría de Pablo May",
          organization_id: org.id,
          group_type_id: group_type.id,
          parent_id: elba_group.id
        },
        actor: admin
      )
      |> Ash.create!()

    pablo_user = Ash.Seed.seed!(User, %{email: "pablo-#{System.unique_integer()}@example.com"})
    pablo_profile = Ash.Seed.seed!(Profile, %{name: "Pablo May", user_id: pablo_user.id})

    # Pablo leads his own nested mentoría...
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: pablo_profile.id, group_id: pablo_group.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    # ...and is also a direct disciple in Elba's mentoría.
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: pablo_profile.id, group_id: elba_group.id},
      actor: admin
    )
    |> Ash.create!()

    event =
      Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          organization_id: org.id,
          is_recurring?: false,
          title: "Celebración",
          date: Date.utc_today(),
          tracks_attendance?: true,
          reporting_group_type_id: group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    SgAdmin.Groups.generate_event_meeting!(event, actor: admin, authorize?: false)

    meeting =
      Meeting
      |> Ash.Query.filter(event_id == ^event.id)
      |> Ash.read_one!(actor: admin, authorize?: false)

    attendance =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(meeting_id == ^meeting.id and profile_id == ^pablo_profile.id)
      |> Ash.Query.load(:source_meeting_attendance_group)
      |> Ash.read_one!(actor: admin, authorize?: false)

    # Because Elba's group attaches to the meeting before Pablo's nested
    # group (parents processed first), the upsert in
    # GenerateAttendancesForGroup keeps Elba's group as the row's source —
    # not Pablo's own group.
    assert attendance.source_meeting_attendance_group.group_id == elba_group.id

    updated =
      attendance
      |> Ash.Changeset.for_update(:update, %{status: :present}, actor: pablo_user)
      |> Ash.update!()

    assert updated.status == :present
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
