defmodule SgAdmin.Groups.WeekMeetingTest do
  use SgAdmin.DataCase, async: true

  import SgAdmin.GroupFixtures

  alias SgAdmin.Groups
  alias SgAdmin.Groups.WeekMeeting

  describe "current/3" do
    test "for a group-scoped event it gets or creates this week's meeting of the group" do
      admin = admin_actor()
      org = create_organization!(admin)
      group = create_group!(admin, org.id, "Culto")
      event = create_tracked_event!(admin, group_id: group.id)

      meeting = WeekMeeting.current(event, group, admin)

      assert meeting.group_id == group.id
      assert meeting.event_id == event.id
      assert meeting.week_date == current_week()
      assert WeekMeeting.current(event, group, admin).id == meeting.id
    end

    test "for an organization-scoped event it returns the shared meeting an admin can generate" do
      %{admin: admin, a: a, event: event} = church!()

      meeting = WeekMeeting.current(event, a, admin)

      assert meeting.event_id == event.id
      assert is_nil(meeting.group_id)
    end

    test "a plain leader gets nil when the shared meeting of the week doesn't exist yet" do
      admin = admin_actor()
      org = create_organization!(admin)
      type = create_group_type!(admin, org.id, "Grupo pequeño", allow_root?: true)
      group = create_group!(admin, org.id, "Grupo A", group_type_id: type.id)
      {leader, _profile} = leader_of!(admin, group)

      event =
        create_tracked_event!(admin, [organization_id: org.id], reporting_group_type_id: type.id)

      assert WeekMeeting.current(event, group, leader) == nil
    end
  end

  describe "for_week/4" do
    test "finds the meeting of the given week and never creates one" do
      %{admin: admin, a: a, event: event} = church!()

      assert %{week_date: week} = WeekMeeting.for_week(event, a, current_week(), admin)
      assert week == current_week()

      last_week = Date.add(current_week(), -7)
      assert WeekMeeting.for_week(event, a, last_week, admin) == nil
      assert WeekMeeting.for_week(event, a, last_week, admin) == nil
    end
  end

  describe "create_for_week/4" do
    test "creates a group-scoped meeting for a past week and attaches the reporting groups" do
      admin = admin_actor()
      org = create_organization!(admin)
      type = create_group_type!(admin, org.id, "Grupo pequeño")
      network = create_group!(admin, org.id, "Red")

      small =
        create_group!(admin, org.id, "Grupo A", parent_id: network.id, group_type_id: type.id)

      event =
        create_tracked_event!(admin, [group_id: network.id], reporting_group_type_id: type.id)

      week = Date.add(current_week(), -14)

      assert {:ok, meeting} = WeekMeeting.create_for_week(event, network, week, admin)
      assert meeting.week_date == week

      attached =
        Groups.list_meeting_attendance_groups!(
          authorize?: false,
          query: [filter: [meeting_id: meeting.id]]
        )

      assert small.id in Enum.map(attached, & &1.group_id)
    end

    test "an admin can generate an organization-scoped meeting; a leader gets :not_supported" do
      %{admin: admin, a: a, event: event} = church!()
      {leader, _profile} = leader_of!(admin, a)
      week = Date.add(current_week(), -7)

      assert {:error, :not_supported} = WeekMeeting.create_for_week(event, a, week, leader)
      assert {:ok, meeting} = WeekMeeting.create_for_week(event, a, week, admin)
      assert meeting.week_date == week
    end
  end

  describe "attendance_group/3" do
    test "returns the row linking the group to the meeting, or nil for an unattached group" do
      %{admin: admin, a: a, org: org, event: event} = church!()
      meeting = WeekMeeting.current(event, a, admin)
      stranger = create_group!(admin, org.id, "Stranger")

      assert %{group_id: group_id, meeting_id: meeting_id} =
               WeekMeeting.attendance_group(meeting, a, admin)

      assert group_id == a.id
      assert meeting_id == meeting.id
      assert WeekMeeting.attendance_group(meeting, stranger, admin) == nil
    end
  end
end
