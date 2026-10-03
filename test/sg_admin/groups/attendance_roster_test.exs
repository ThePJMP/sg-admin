defmodule SgAdmin.Groups.AttendanceRosterTest do
  use SgAdmin.DataCase, async: true

  import SgAdmin.GroupFixtures

  alias SgAdmin.Groups.AttendanceRoster
  alias SgAdmin.Groups.WeekMeeting

  defp names(attendances), do: Enum.map(attendances, & &1.profile.name)

  describe "list/4" do
    test "a group sees only the rows its own roster contributed to a shared meeting" do
      %{admin: admin, a: a, b: b, event: event} = church!()
      meeting = WeekMeeting.current(event, a, admin)

      assert names(AttendanceRoster.list(meeting, a, admin, [])) == ["A Member 1", "A Member 2"]
      assert names(AttendanceRoster.list(meeting, b, admin, [])) == ["B Member 1", "B Member 2"]
    end

    test "the organizing group sees every row, sorted by source roster then name" do
      %{admin: admin, network: network, small_type: small_type} = church!()

      event =
        create_tracked_event!(admin, [group_id: network.id],
          reporting_group_type_id: small_type.id
        )

      {:ok, meeting} = WeekMeeting.create_for_week(event, network, current_week(), admin)

      assert meeting.group_id == network.id

      assert names(AttendanceRoster.list(meeting, network, admin, [])) ==
               ["A Member 1", "A Member 2", "B Member 1", "B Member 2"]
    end

    test "a member whose row was claimed by another group still shows up in their own group" do
      %{admin: admin, a: a, b: b, event: event} = church!()
      shared = create_profile!("Shared Person")
      add_member!(admin, a, shared)
      add_member!(admin, b, shared)

      {:ok, meeting} =
        WeekMeeting.create_for_week(event, a, Date.add(current_week(), -7), admin)

      assert "Shared Person" in names(AttendanceRoster.list(meeting, a, admin, []))
      assert "Shared Person" in names(AttendanceRoster.list(meeting, b, admin, []))
      refute "A Member 1" in names(AttendanceRoster.list(meeting, b, admin, []))
    end
  end

  describe "member_history/3" do
    test "is empty without an event" do
      assert AttendanceRoster.member_history(nil, admin_actor(), []) == %{}
    end

    test "maps each profile of the event to its six-week history" do
      %{admin: admin, a: a, event: event} = church!()
      history = AttendanceRoster.member_history(event, admin, [])

      [member | _] =
        SgAdmin.Groups.list_group_memberships!(
          authorize?: false,
          query: [filter: [group_id: a.id]]
        )

      assert %{statuses: statuses} = history[member.profile_id]
      assert is_list(statuses)
    end
  end
end
