defmodule SgAdmin.Groups.AttendanceNetworkTest do
  use SgAdmin.DataCase, async: true

  import SgAdmin.GroupFixtures

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups
  alias SgAdmin.Groups.AttendanceNetwork
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup
  alias SgAdmin.Groups.WeekMeeting

  setup do
    world = church!()
    meeting = WeekMeeting.current(world.event, world.a, world.admin)

    attendance_groups =
      Groups.list_meeting_attendance_groups!(
        authorize?: false,
        query: [filter: [meeting_id: meeting.id]],
        load: [:group]
      )

    Map.merge(world, %{meeting: meeting, attendance_groups: attendance_groups})
  end

  defp group_ids(rows), do: rows |> Enum.map(& &1.group_id) |> Enum.sort()

  describe "switchable_groups/3" do
    test "an admin can switch to every attached group", ctx do
      assert group_ids(
               AttendanceNetwork.switchable_groups(ctx.attendance_groups, ctx.org.id, ctx.admin)
             ) ==
               Enum.sort([ctx.a.id, ctx.b.id, ctx.c.id])
    end

    test "a network leader reaches the groups below it, not another network's", ctx do
      {leader, _} = leader_of!(ctx.admin, ctx.network)

      assert group_ids(
               AttendanceNetwork.switchable_groups(ctx.attendance_groups, ctx.org.id, leader)
             ) ==
               Enum.sort([ctx.a.id, ctx.b.id])
    end

    test "a small-group leader reaches only their own group", ctx do
      {leader, _} = leader_of!(ctx.admin, ctx.a)

      assert group_ids(
               AttendanceNetwork.switchable_groups(ctx.attendance_groups, ctx.org.id, leader)
             ) ==
               [ctx.a.id]
    end

    test "a user with no profile reaches nothing", ctx do
      assert AttendanceNetwork.switchable_groups(
               ctx.attendance_groups,
               ctx.org.id,
               userless_profile_actor()
             ) == []
    end
  end

  describe "filter_manageable/3" do
    test "keeps the ids the actor leads directly or through an ancestor", ctx do
      {leader, _} = leader_of!(ctx.admin, ctx.network)
      ids = [ctx.a.id, ctx.b.id, ctx.c.id, ctx.network.id]

      assert Enum.sort(AttendanceNetwork.filter_manageable(ids, ctx.org.id, leader)) ==
               Enum.sort([ctx.a.id, ctx.b.id, ctx.network.id])
    end

    test "admins keep every id and profile-less users none", ctx do
      ids = [ctx.a.id, ctx.c.id]

      assert AttendanceNetwork.filter_manageable(ids, ctx.org.id, ctx.admin) == ids
      assert AttendanceNetwork.filter_manageable(ids, ctx.org.id, userless_profile_actor()) == []
    end

    test "never loops on a corrupt parent chain longer than the hop limit", ctx do
      deep =
        Enum.reduce(1..12, ctx.network, fn n, parent ->
          create_group!(ctx.admin, ctx.org.id, "Deep #{n}", parent_id: parent.id)
        end)

      {leader, _} = leader_of!(ctx.admin, ctx.network)

      assert AttendanceNetwork.filter_manageable([deep.id], ctx.org.id, leader) == []
    end
  end

  describe "leads_directly?/2" do
    test "is true for the led group itself and false for groups below it", ctx do
      {leader, _} = leader_of!(ctx.admin, ctx.network)

      assert AttendanceNetwork.leads_directly?(ctx.network, leader)
      refute AttendanceNetwork.leads_directly?(ctx.a, leader)
      refute AttendanceNetwork.leads_directly?(ctx.a, userless_profile_actor())
    end
  end

  describe "other_led_groups/3" do
    test "expands a led network into its descendants that take attendance", ctx do
      {leader, _} = leader_of!(ctx.admin, ctx.network)

      result = AttendanceNetwork.other_led_groups([], ctx.org.id, leader)

      assert Enum.map(result, fn {group, network_name} -> {group.name, network_name} end) ==
               [{"Grupo A", "Red Norte"}, {"Grupo B", "Red Norte"}]
    end

    test "lists a directly led group that takes attendance as itself", ctx do
      {leader, _} = leader_of!(ctx.admin, ctx.a)

      assert [{group, nil}] = AttendanceNetwork.other_led_groups([], ctx.org.id, leader)
      assert group.id == ctx.a.id
    end

    test "skips groups already reachable from the switcher", ctx do
      {leader, _} = leader_of!(ctx.admin, ctx.a)
      switchable = Enum.filter(ctx.attendance_groups, &(&1.group_id == ctx.a.id))

      assert AttendanceNetwork.other_led_groups(switchable, ctx.org.id, leader) == []
    end

    test "is empty for a user with no profile", ctx do
      assert AttendanceNetwork.other_led_groups([], ctx.org.id, userless_profile_actor()) == []
    end
  end

  describe "leaders" do
    test "leader_names_by_group_id/3 maps each group to its leader's name", ctx do
      {_, _} = leader_of!(ctx.admin, ctx.a, "Ana Lider")
      {_, _} = leader_of!(ctx.admin, ctx.b, "Beto Lider")
      managed = ActorManagesMembershipGroup.managed_group_ids(ActorProfile.id(ctx.admin))

      assert AttendanceNetwork.leader_names_by_group_id(
               [ctx.a.id, ctx.b.id, ctx.c.id],
               ctx.admin,
               managed
             ) ==
               %{ctx.a.id => "Ana Lider", ctx.b.id => "Beto Lider"}

      assert AttendanceNetwork.leader_names_by_group_id([], ctx.admin, managed) == %{}
    end

    test "group_leader_name/3 is the active leader's name or nil", ctx do
      {_, _} = leader_of!(ctx.admin, ctx.a, "Ana Lider")
      managed = ActorManagesMembershipGroup.managed_group_ids(ActorProfile.id(ctx.admin))

      assert AttendanceNetwork.group_leader_name(ctx.a, ctx.admin, managed) == "Ana Lider"
      assert AttendanceNetwork.group_leader_name(ctx.b, ctx.admin, managed) == nil
    end
  end

  describe "sidebar_group_counts/3" do
    test "counts each group's rows and how many are still unmarked", ctx do
      assert AttendanceNetwork.sidebar_group_counts(ctx.event, current_week(), ctx.admin) ==
               %{ctx.a.id => {2, 2}, ctx.b.id => {2, 2}, ctx.c.id => {2, 2}}

      [row | _] =
        Groups.list_meeting_attendances!(
          authorize?: false,
          query: [filter: [meeting_id: ctx.meeting.id]],
          load: [source_meeting_attendance_group: [:group]]
        )
        |> Enum.filter(&(AttendanceNetwork.source_group_id(&1) == ctx.a.id))

      Groups.set_attendance_status!(row, %{status: :present}, actor: ctx.admin)

      assert AttendanceNetwork.sidebar_group_counts(ctx.event, current_week(), ctx.admin)[
               ctx.a.id
             ] ==
               {2, 1}
    end

    test "is empty without an event", ctx do
      assert AttendanceNetwork.sidebar_group_counts(nil, current_week(), ctx.admin) == %{}
    end
  end

  describe "source_group_id/1 and source_label/1" do
    test "describe where an attendance row came from", ctx do
      rows =
        Groups.list_meeting_attendances!(
          authorize?: false,
          query: [filter: [meeting_id: ctx.meeting.id]],
          load: [
            source_meeting_attendance_group: [:group],
            source_meeting_attendance_title: [:title]
          ]
        )

      row = Enum.find(rows, &(AttendanceNetwork.source_group_id(&1) == ctx.b.id))

      assert AttendanceNetwork.source_label(row) == "Grupo B"
      assert AttendanceNetwork.source_group_id(%{}) == nil
      assert AttendanceNetwork.source_label(%{}) == ""
    end
  end

  describe "default_viewing_group/2" do
    test "a group-scoped event opens on its own group", ctx do
      event =
        [group_id: ctx.network.id]
        |> then(&create_tracked_event!(ctx.admin, &1))
        |> Ash.load!(:group, authorize?: false)

      assert AttendanceNetwork.default_viewing_group(event, ctx.admin).id == ctx.network.id
    end

    test "an organization-scoped event opens on the first group the actor manages", ctx do
      {leader, _} = leader_of!(ctx.admin, ctx.b)

      assert AttendanceNetwork.default_viewing_group(ctx.event, ctx.admin).name == "Grupo A"
      assert AttendanceNetwork.default_viewing_group(ctx.event, leader).id == ctx.b.id
    end

    test "is nil when the actor manages none of the attached groups", ctx do
      assert AttendanceNetwork.default_viewing_group(ctx.event, userless_profile_actor()) == nil
    end
  end

  describe "meeting_groups/3" do
    test "lists the attached groups by name and the organization's free ones", ctx do
      extra = create_group!(ctx.admin, ctx.org.id, "Aaa Free")

      %{attached: attached, attachable: attachable} =
        AttendanceNetwork.meeting_groups(ctx.meeting, ctx.a, ctx.admin)

      assert Enum.map(attached, & &1.group.name) == ["Grupo A", "Grupo B", "Grupo C"]
      assert extra.id in Enum.map(attachable, & &1.id)
      refute ctx.a.id in Enum.map(attachable, & &1.id)
      assert Enum.map(attachable, & &1.name) == Enum.sort(Enum.map(attachable, & &1.name))
    end
  end

  describe "tracked_events/3" do
    test "adds the shared organization event to the group's own, without repeating", ctx do
      own = create_tracked_event!(ctx.admin, group_id: ctx.a.id)

      events = AttendanceNetwork.tracked_events(ctx.a, own, ctx.admin)

      assert Enum.sort(Enum.map(events, & &1.id)) == Enum.sort([own.id, ctx.event.id])
      assert length(events) == length(Enum.uniq_by(events, & &1.id))
    end

    test "starts with the given event even when the group has no tracked events", ctx do
      assert [first | _] = AttendanceNetwork.tracked_events(ctx.network, ctx.event, ctx.admin)
      assert first.id == ctx.event.id
    end
  end
end
