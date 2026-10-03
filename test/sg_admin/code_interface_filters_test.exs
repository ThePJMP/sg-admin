defmodule SgAdmin.CodeInterfaceFiltersTest do
  @moduledoc """
  The LiveViews read through the domains' code interfaces with keyword
  filters (`query: [filter: ...]`) instead of building `Ash.Query`s. Operator
  names and nested shapes only fail when the query runs, so each shape the web
  layer uses is exercised here against real rows.
  """
  use SgAdmin.DataCase, async: true

  import SgAdmin.GroupFixtures

  alias SgAdmin.{Accounts, FollowUp, Groups}
  alias SgAdmin.FollowUp.Activity
  alias SgAdmin.Groups.WeekMeeting

  defp ids(records), do: records |> Enum.map(& &1.id) |> Enum.sort()
  defp names(records), do: records |> Enum.map(& &1.name) |> Enum.sort()

  describe "Accounts.list_profiles!/1" do
    test "phone: [contains: ...] with a limit" do
      admin = admin_actor()
      one = Ash.Seed.seed!(Accounts.Profile, %{name: "One", phone: "+525512345678"})
      _two = Ash.Seed.seed!(Accounts.Profile, %{name: "Two", phone: "+529999999999"})

      assert ids(
               Accounts.list_profiles!(
                 actor: admin,
                 query: [filter: [phone: [contains: "5512345678"]], limit: 5]
               )
             ) == [one.id]
    end

    test "user_id: [is_nil: true] finds profiles with no login" do
      admin = admin_actor()
      loner = create_profile!("No Login")

      result = Accounts.list_profiles!(actor: admin, query: [filter: [user_id: [is_nil: true]]])

      assert loner.id in ids(result)
      assert Enum.all?(result, &is_nil(&1.user_id))
    end

    test "select: keeps only the requested fields loaded" do
      admin = admin_actor()
      Ash.Seed.seed!(Accounts.Profile, %{name: "Phone Only", phone: "+521111111111"})

      [profile | _] =
        Accounts.list_profiles!(
          actor: admin,
          query: [filter: [name: "Phone Only"], select: [:id, :phone]]
        )

      assert profile.phone == "+521111111111"
      assert %Ash.NotLoaded{} = profile.name
    end

    test "id: [in: ids] with a load" do
      a = create_profile!("In A")
      _b = create_profile!("In B")

      assert [%{id: id}] =
               Accounts.list_profiles!(
                 authorize?: false,
                 query: [filter: [id: [in: [a.id]]]],
                 load: [:follow_up_owner]
               )

      assert id == a.id
    end
  end

  describe "Accounts.search_profiles_by_name!/3" do
    test "matches both words anywhere in the name, ignoring case, and honours :limit" do
      admin = admin_actor()
      create_profile!("Maria Lopez Ruiz")
      create_profile!("Lopez Maria")
      create_profile!("Pedro Lopez")

      assert names(Accounts.search_profiles_by_name!("maria", "LOPEZ", actor: admin)) ==
               ["Lopez Maria", "Maria Lopez Ruiz"]

      assert length(Accounts.search_profiles_by_name!("maria", "lopez", actor: admin, limit: 1)) ==
               1
    end

    test "treats % and _ literally" do
      admin = admin_actor()
      create_profile!("Ana 100% Real")
      create_profile!("Ana 100 Real")

      assert names(Accounts.search_profiles_by_name!("ana", "100%", actor: admin)) ==
               ["Ana 100% Real"]
    end
  end

  describe "Groups" do
    test "week_date: [greater_than_or_equal: ...] on meetings" do
      %{admin: admin, a: a, event: event} = church!()
      {:ok, old} = WeekMeeting.create_for_week(event, a, Date.add(current_week(), -70), admin)
      current = WeekMeeting.current(event, a, admin)
      cutoff = Date.add(current_week(), -42)

      result =
        Groups.list_group_meetings!(
          authorize?: false,
          query: [filter: [event_id: event.id, week_date: [greater_than_or_equal: cutoff]]]
        )

      assert current.id in ids(result)
      refute old.id in ids(result)
    end

    test "nested filters on attendances and on attendance groups" do
      %{admin: admin, a: a, event: event} = church!()
      meeting = WeekMeeting.current(event, a, admin)

      attendances =
        Groups.list_meeting_attendances!(
          authorize?: false,
          query: [filter: [meeting: [group_id: a.id], status: [in: [:present, :justified]]]],
          load: [:meeting]
        )

      assert attendances == []

      shared =
        Groups.list_meeting_attendance_groups!(
          actor: admin,
          query: [
            filter: [
              group_id: a.id,
              meeting: [week_date: current_week(), event_id: [is_nil: false]]
            ]
          ],
          load: [meeting: [:event]]
        )

      assert [%{meeting: %{id: meeting_id, event: %{id: event_id}}}] = shared
      assert meeting_id == meeting.id
      assert event_id == event.id
    end

    test "memberships filtered through the group's organization, with nested loads" do
      %{admin: admin, org: org, a: a} = church!()
      other_org = create_organization!(admin, "Other")
      foreign = create_group!(admin, other_org.id, "Foreign")
      add_member!(admin, foreign, create_profile!("Foreign Member"))

      result =
        Groups.list_group_memberships!(
          authorize?: false,
          query: [
            filter: [active: true, approval_status: :approved, group: [organization_id: org.id]]
          ],
          load: [group: [:parent]]
        )

      assert length(result) == 6
      assert Enum.all?(result, &(&1.group.organization_id == org.id))
      assert Enum.find(result, &(&1.group_id == a.id)).group.parent.name == "Red Norte"
    end

    test "events by organization, tracking flag and reporting type list" do
      %{admin: admin, org: org, small_type: small_type, network_type: network_type, event: event} =
        church!()

      other =
        create_tracked_event!(admin, [organization_id: org.id],
          reporting_group_type_id: network_type.id
        )

      result =
        Groups.list_events!(
          authorize?: false,
          query: [
            filter: [
              organization_id: org.id,
              tracks_attendance?: true,
              reporting_group_type_id: [in: [small_type.id]]
            ]
          ]
        )

      assert ids(result) == [event.id]
      refute other.id in ids(result)
    end

    test "group type nestings by parent and child" do
      %{admin: admin, network_type: network_type, small_type: small_type} = church!()

      assert [_one] =
               Groups.list_group_type_nestings!(
                 actor: admin,
                 query: [filter: [parent_type_id: network_type.id, child_type_id: small_type.id]]
               )

      assert [] ==
               Groups.list_group_type_nestings!(
                 actor: admin,
                 query: [filter: [parent_type_id: small_type.id, child_type_id: network_type.id]]
               )
    end

    test "groups sorted by name and the including-archived variants" do
      %{admin: admin, a: a} = church!()
      Groups.destroy_group!(Groups.get_group!(a.id, actor: admin), actor: admin)

      sorted = Groups.list_group_types!(actor: admin, query: [sort: [name: :asc]])
      assert Enum.map(sorted, & &1.name) == ["Grupo pequeño", "Red"]

      assert a.id in ids(Groups.list_groups_including_archived!(actor: admin))
      refute a.id in ids(Groups.list_groups!(actor: admin))
      assert Groups.get_group_including_archived!(a.id, actor: admin).archived_at
    end

    test "count_groups_of_type!/2 and leader_of_any_group?/2" do
      %{admin: admin, small_type: small_type, network_type: network_type, a: a} = church!()

      assert Groups.count_groups_of_type!(small_type.id, actor: admin) == 3
      assert Groups.count_groups_of_type!(network_type.id, actor: admin) == 2

      {_user, leader} = leader_of!(admin, a)
      {_user, plain} = user_with_profile!("Plain")

      assert Groups.leader_of_any_group?(leader.id, authorize?: false)
      refute Groups.leader_of_any_group?(plain.id, authorize?: false)
    end
  end

  describe "FollowUp" do
    setup do
      admin = admin_actor()
      {_u, me} = user_with_profile!("Me")
      {_u, other} = user_with_profile!("Other")
      target = create_profile!("Target")

      seed = fn attrs ->
        Ash.Seed.seed!(Activity, Map.merge(%{kind: :task, status: :pending, body: "x"}, attrs))
      end

      %{admin: admin, me: me, other: other, target: target, seed: seed}
    end

    test "or: / is_nil: pending tasks assigned to me or created by me and unassigned", ctx do
      mine = ctx.seed.(%{assigned_to_id: ctx.me.id, created_by_id: ctx.other.id})
      unassigned = ctx.seed.(%{created_by_id: ctx.me.id})
      _theirs = ctx.seed.(%{assigned_to_id: ctx.other.id, created_by_id: ctx.me.id})
      _done = ctx.seed.(%{assigned_to_id: ctx.me.id, status: :done})

      result =
        FollowUp.list_activities!(
          authorize?: false,
          query: [
            filter: [
              kind: :task,
              status: :pending,
              or: [
                [assigned_to_id: ctx.me.id],
                [assigned_to_id: [is_nil: true], created_by_id: ctx.me.id]
              ]
            ]
          ]
        )

      assert ids(result) == Enum.sort([mine.id, unassigned.id])
    end

    test "not: [kind: [in: ...]] with in: and select:", ctx do
      call = ctx.seed.(%{kind: :call, profile_id: ctx.target.id})
      _handoff = ctx.seed.(%{kind: :handoff, profile_id: ctx.target.id})

      result =
        FollowUp.list_activities!(
          authorize?: false,
          query: [
            filter: [
              profile_id: [in: [ctx.target.id]],
              not: [kind: [in: [:handoff, :case_opened]]]
            ],
            select: [:profile_id, :inserted_at]
          ]
        )

      assert [%{id: id, profile_id: profile_id}] = result
      assert id == call.id
      assert profile_id == ctx.target.id
    end

    test "filtering by person with a descending sort and a load", ctx do
      first = ctx.seed.(%{kind: :note, profile_id: ctx.target.id, created_by_id: ctx.me.id})
      second = ctx.seed.(%{kind: :note, profile_id: ctx.target.id, created_by_id: ctx.me.id})

      result =
        FollowUp.list_activities!(
          authorize?: false,
          query: [filter: [profile_id: ctx.target.id], sort: [inserted_at: :desc]],
          load: [:created_by]
        )

      assert ids(result) == Enum.sort([first.id, second.id])
      assert Enum.all?(result, &(&1.created_by.id == ctx.me.id))

      assert result |> Enum.map(& &1.inserted_at) ==
               result |> Enum.map(& &1.inserted_at) |> Enum.sort({:desc, DateTime})
    end

    test "get_activity/2 returns {:ok, activity} or an error tuple", ctx do
      activity = ctx.seed.(%{kind: :note, profile_id: ctx.target.id})

      assert {:ok, %{id: id}} = FollowUp.get_activity(activity.id, authorize?: false)
      assert id == activity.id
      assert {:error, _} = FollowUp.get_activity(Ash.UUID.generate(), authorize?: false)
    end
  end

  describe "FollowUp track team helpers" do
    import SgAdmin.FollowUpFixtures, only: [track!: 3, team_member!: 4]

    test "on_any_track_team?/2 and track_coordinator?/3 tell the two roles apart" do
      admin = admin_actor()
      org = create_organization!(admin)
      %{track: track} = track!(admin, org.id, [])
      other = track!(admin, org.id, name: "Other route").track
      coordinator = create_profile!("Coordinator")
      capturer = create_profile!("Capturer")
      outsider = create_profile!("Outsider")
      team_member!(admin, track, coordinator, :coordinator)
      team_member!(admin, track, capturer, :capture)

      assert FollowUp.on_any_track_team?(coordinator.id, authorize?: false)
      assert FollowUp.on_any_track_team?(capturer.id, authorize?: false)
      refute FollowUp.on_any_track_team?(outsider.id, authorize?: false)

      assert FollowUp.track_coordinator?(track.id, coordinator.id, authorize?: false)
      refute FollowUp.track_coordinator?(track.id, capturer.id, authorize?: false)
      refute FollowUp.track_coordinator?(other.id, coordinator.id, authorize?: false)
    end
  end
end
