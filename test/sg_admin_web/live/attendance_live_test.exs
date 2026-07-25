defmodule SgAdminWeb.AttendanceLiveTest do
  @moduledoc """
  Covers the main prototype flow per PLAN.md: a group leader takes
  attendance for the current week's meeting.
  """
  use SgAdminWeb.ConnCase, async: true
  require Ash.Query

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, Membership, Organization}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp create_group!(actor) do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
      |> Ash.create!()

    Group
    |> Ash.Changeset.for_create(
      :create,
      %{name: "Grupo A", organization_id: org.id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp create_member!(actor, group, opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, "Miembro")
    user = Ash.Seed.seed!(User, %{email: "member-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})

    attrs =
      Map.merge(%{profile_id: profile.id, group_id: group.id}, Map.new(opts))

    membership =
      Membership
      |> Ash.Changeset.for_create(:create, attrs, actor: actor)
      |> Ash.create!()

    %{membership | profile: profile}
  end

  defp leader_actor(group) do
    admin = admin_actor()
    user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Lider", user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(:create,
      %{group_id: group.id, profile_id: profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    user
  end

  test "a group leader can take attendance for the current week", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    member = create_member!(admin, group)
    leader = leader_actor(group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/attendance")

    assert has_element?(view, "span", member.profile.name)

    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(profile_id == ^member.profile_id)
      |> Ash.read!(actor: admin)

    assert attendance.status == :unmarked

    view
    |> element("button[phx-value-id='#{attendance.id}'][phx-value-status='present']")
    |> render_click()

    updated =
      SgAdmin.Groups.Attendance
      |> Ash.get!(attendance.id, actor: admin)

    assert updated.status == :present

    view
    |> element("#visitor_count")
    |> render_blur(%{"visitor_count" => "3"})

    meeting = SgAdmin.Groups.Meeting |> Ash.get!(attendance.meeting_id, actor: admin)
    assert meeting.visitor_count == 3
  end

  test "a group leader can mark a member justified and record the absence reason", %{
    conn: conn
  } do
    admin = admin_actor()
    group = create_group!(admin)
    member = create_member!(admin, group)
    leader = leader_actor(group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/attendance")

    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(profile_id == ^member.profile_id)
      |> Ash.read!(actor: admin)

    view
    |> element("button[phx-value-id='#{attendance.id}'][phx-value-status='justified']")
    |> render_click()

    view
    |> element("select[phx-value-id='#{attendance.id}']")
    |> render_change(%{"id" => attendance.id, "absence_reason" => "illness"})

    updated = SgAdmin.Groups.Attendance |> Ash.get!(attendance.id, actor: admin)
    assert updated.status == :justified
    assert updated.absence_reason == :illness

    view
    |> element("select[phx-value-id='#{attendance.id}']")
    |> render_change(%{"id" => attendance.id, "absence_reason" => "other"})

    view
    |> element("input[phx-value-id='#{attendance.id}'][name='absence_reason_note']")
    |> render_blur(%{"absence_reason_note" => "Se mudó de ciudad"})

    updated = SgAdmin.Groups.Attendance |> Ash.get!(attendance.id, actor: admin)
    assert updated.absence_reason == :other
    assert updated.absence_reason_note == "Se mudó de ciudad"
  end

  test "a leader can attach another group to the meeting and see attendances for both", %{
    conn: conn
  } do
    admin = admin_actor()
    culto = create_group!(admin)
    leader = leader_actor(culto)

    org_id = culto.organization_id

    mentoria =
      SgAdmin.Groups.Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoria", organization_id: org_id},
        actor: admin
      )
      |> Ash.create!()

    mentoria_member = create_member!(admin, mentoria)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{culto.id}/attendance")

    refute has_element?(view, "span", mentoria_member.profile.name)
    assert has_element?(view, "option", "Mentoria")

    view
    |> form("form[phx-submit='attach_group']", %{"group_id" => mentoria.id})
    |> render_submit()

    assert has_element?(view, "span", mentoria_member.profile.name)
    assert has_element?(view, "li", "Mentoria")

    attached =
      SgAdmin.Groups.MeetingAttendanceGroup
      |> Ash.Query.filter(group_id == ^mentoria.id)
      |> Ash.read!(actor: admin)

    assert [meeting_attendance_group] = attached

    view
    |> element("button[phx-click='detach_group'][phx-value-id='#{meeting_attendance_group.id}']")
    |> render_click()

    refute has_element?(view, "li", "Mentoria")

    assert SgAdmin.Groups.MeetingAttendanceGroup
           |> Ash.get!(meeting_attendance_group.id, actor: admin, not_found_error?: false) == nil
  end

  test "a mentor visiting their own group's page lands on the shared meeting, seeing only their roster",
       %{conn: conn} do
    admin = admin_actor()
    culto = create_group!(admin)
    culto_leader = leader_actor(culto)
    culto_member = create_member!(admin, culto, name: "Miembro Culto")

    org_id = culto.organization_id

    mentoria =
      SgAdmin.Groups.Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoria", organization_id: org_id},
        actor: admin
      )
      |> Ash.create!()

    mentor = leader_actor(mentoria)
    mentoria_member = create_member!(admin, mentoria, name: "Miembro Mentoria")

    {:ok, culto_view, _html} =
      conn
      |> log_in_user(culto_leader)
      |> live(~p"/groups/#{culto.id}/attendance")

    culto_view
    |> form("form[phx-submit='attach_group']", %{"group_id" => mentoria.id})
    |> render_submit()

    {:ok, mentor_view, _html} =
      conn
      |> log_in_user(mentor)
      |> live(~p"/groups/#{mentoria.id}/attendance")

    assert has_element?(mentor_view, "span", mentoria_member.profile.name)
    refute has_element?(mentor_view, "span", culto_member.profile.name)
    refute has_element?(mentor_view, "h2", "Grupos que aportan asistencia")

    all_meetings =
      SgAdmin.Groups.Meeting
      |> Ash.Query.filter(group_id == ^mentoria.id)
      |> Ash.read!(actor: admin)

    assert all_meetings == []

    assert has_element?(culto_view, "span", mentoria_member.profile.name)
    assert has_element?(culto_view, "span", culto_member.profile.name)
  end

  test "visiting a past week with no meeting shows an empty state instead of auto-creating one",
       %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    leader = leader_actor(group)

    past_week =
      Date.utc_today() |> Date.add(-30) |> Date.beginning_of_week() |> Date.to_iso8601()

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/attendance?week=#{past_week}")

    assert has_element?(view, "p", "No hay una reunión para esta semana todavía.")
    refute has_element?(view, "button", "Crear reunión para esta fecha") == false

    all_meetings = SgAdmin.Groups.Meeting |> Ash.Query.filter(group_id == ^group.id) |> Ash.read!(actor: admin)
    assert all_meetings == []
  end

  test "a leader can manually create a one-off meeting for a past week", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    member = create_member!(admin, group)
    leader = leader_actor(group)

    past_week = Date.utc_today() |> Date.add(-30) |> Date.beginning_of_week()
    past_week_string = Date.to_iso8601(past_week)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/attendance?week=#{past_week_string}")

    view
    |> element("button[phx-click='create_meeting_for_week']")
    |> render_click()

    refute has_element?(view, "p", "No hay una reunión para esta semana todavía.")
    assert has_element?(view, "span", member.profile.name)

    [meeting] =
      SgAdmin.Groups.Meeting |> Ash.Query.filter(group_id == ^group.id) |> Ash.read!(actor: admin)

    assert meeting.week_date == past_week
  end

  test "the auto-attach-by-type control only appears when the group has an event schedule, and attaches matching descendants",
       %{conn: conn} do
    admin = admin_actor()
    org =
      SgAdmin.Groups.Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    mentoria_type =
      SgAdmin.Groups.GroupType
      |> Ash.Changeset.for_create(:create, %{name: "Mentoria", organization_id: org.id}, actor: admin)
      |> Ash.create!()

    culto =
      SgAdmin.Groups.Group
      |> Ash.Changeset.for_create(:create, %{name: "Culto", organization_id: org.id}, actor: admin)
      |> Ash.create!()

    mentoria =
      SgAdmin.Groups.Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoria A", organization_id: org.id, parent_id: culto.id, group_type_id: mentoria_type.id},
        actor: admin
      )
      |> Ash.create!()

    leader = leader_actor(culto)

    past_week =
      Date.utc_today() |> Date.add(-30) |> Date.beginning_of_week() |> Date.to_iso8601()

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{culto.id}/attendance?week=#{past_week}")

    refute has_element?(view, "button[phx-click='create_meeting_and_attach_type']")

    schedule =
      SgAdmin.Groups.Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          group_id: culto.id,
          is_recurring?: true,
          tracks_attendance?: true,
          reporting_group_type_id: mentoria_type.id,
          weekday: 1
        },
        actor: admin
      )
      |> Ash.create!()

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{culto.id}/attendance?week=#{past_week}")

    view
    |> element(
      "button[phx-click='create_meeting_and_attach_type'][phx-value-event_schedule_id='#{schedule.id}']"
    )
    |> render_click()

    [meeting] =
      SgAdmin.Groups.Meeting |> Ash.Query.filter(group_id == ^culto.id) |> Ash.read!(actor: admin)

    attached_group_ids =
      SgAdmin.Groups.MeetingAttendanceGroup
      |> Ash.Query.filter(meeting_id == ^meeting.id)
      |> Ash.read!(actor: admin)
      |> Enum.map(& &1.group_id)

    assert mentoria.id in attached_group_ids
  end

  test "prev/next week navigation changes the displayed date without creating meetings for weeks not visited",
       %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    leader = leader_actor(group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/attendance")

    view
    |> element("a", "‹")
    |> render_click()

    assert has_element?(view, "p", "No hay una reunión para esta semana todavía.")

    all_meetings =
      SgAdmin.Groups.Meeting |> Ash.Query.filter(group_id == ^group.id) |> Ash.read!(actor: admin)

    assert length(all_meetings) == 1
  end

  test "a leader with no groups sees an empty state on the home page", %{conn: conn} do
    user = Ash.Seed.seed!(User, %{email: "noleader-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Sin Grupo", user_id: user.id})

    {:ok, _view, html} =
      conn
      |> log_in_user(user)
      |> live(~p"/")

    assert html =~ "No lideras ningún grupo"
  end
end
