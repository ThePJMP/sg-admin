defmodule SgAdmin.Groups.MeetingAttendanceTest do
  @moduledoc """
  Covers the non-trivial business rules around `Meeting` and `Attendance`
  per PLAN.md: `get_or_create_current` resolving/creating the current
  week's meeting, automatic `Attendance` generation for active memberships on
  meeting creation, and the unique identities that prevent duplicates.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}

  alias SgAdmin.Groups.{
    Attendance,
    Group,
    Meeting,
    MeetingAttendanceGroup,
    Membership,
    Organization
  }

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp actor_with_profile!(name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})
    {user, profile}
  end

  defp create_group!(actor, opts \\ []) do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
      |> Ash.create!()

    attrs = %{name: Keyword.get(opts, :name, "Grupo A"), organization_id: org.id, parent_id: nil}

    Group
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  defp assign_leader!(actor, group, profile, role \\ :leader) do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, profile_id: profile.id, role: role},
      actor: actor
    )
    |> Ash.create!()
  end

  defp create_membership!(actor, group, opts \\ []) do
    user = Ash.Seed.seed!(User, %{email: "profile-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Miembro", user_id: user.id})

    attrs =
      %{profile_id: profile.id, group_id: group.id}
      |> Map.merge(Map.new(opts))

    Membership
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  test "creating a meeting generates attendances for active memberships only" do
    actor = admin_actor()
    group = create_group!(actor)
    active_membership = create_membership!(actor, group)
    inactive_membership = create_membership!(actor, group, active: false)

    meeting =
      Meeting
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, week_date: ~D[2026-07-20]},
        actor: actor
      )
      |> Ash.create!()

    attendances = Ash.load!(meeting, [:attendances], actor: actor).attendances

    assert length(attendances) == 1
    assert [%Attendance{profile_id: profile_id, status: :unmarked}] = attendances
    assert profile_id == active_membership.profile_id
    refute Enum.any?(attendances, &(&1.profile_id == inactive_membership.profile_id))
  end

  describe "membership added after the meeting exists" do
    defp meeting_for_week!(actor, group, week_date) do
      Meeting
      |> Ash.Changeset.for_create(:create, %{group_id: group.id, week_date: week_date},
        actor: actor
      )
      |> Ash.create!()
    end

    defp attendance_profile_ids(actor, meeting) do
      meeting
      |> Ash.load!([:attendances], actor: actor)
      |> Map.fetch!(:attendances)
      |> Enum.map(& &1.profile_id)
    end

    test "appears in the current week's attendances" do
      actor = admin_actor()
      group = create_group!(actor)
      meeting = meeting_for_week!(actor, group, Date.beginning_of_week(SgAdmin.LocalDate.today()))

      late = create_membership!(actor, group)

      assert attendance_profile_ids(actor, meeting) == [late.profile_id]
    end

    test "a pending membership only appears once approved" do
      actor = admin_actor()
      group = create_group!(actor)
      meeting = meeting_for_week!(actor, group, Date.beginning_of_week(SgAdmin.LocalDate.today()))

      profile = Ash.Seed.seed!(Profile, %{name: "Pendiente"})

      pending =
        Ash.Seed.seed!(Membership, %{
          group_id: group.id,
          profile_id: profile.id,
          approval_status: :pending
        })

      assert attendance_profile_ids(actor, meeting) == []

      pending |> Ash.Changeset.for_update(:approve, %{}, actor: actor) |> Ash.update!()
      assert attendance_profile_ids(actor, meeting) == [pending.profile_id]
    end

    test "past weeks are left untouched" do
      actor = admin_actor()
      group = create_group!(actor)
      past = Date.beginning_of_week(Date.add(SgAdmin.LocalDate.today(), -14))
      meeting = meeting_for_week!(actor, group, past)

      create_membership!(actor, group)

      assert attendance_profile_ids(actor, meeting) == []
    end
  end

  test "creating a meeting with no active memberships generates zero attendances" do
    actor = admin_actor()
    group = create_group!(actor)

    meeting =
      Meeting
      |> Ash.Changeset.for_create(:create, %{group_id: group.id, week_date: ~D[2026-07-20]},
        actor: actor
      )
      |> Ash.create!()

    attendances = Ash.load!(meeting, [:attendances], actor: actor).attendances
    assert attendances == []
  end

  test "a group cannot have two meetings for the same week" do
    actor = admin_actor()
    group = create_group!(actor)

    Meeting
    |> Ash.Changeset.for_create(:create, %{group_id: group.id, week_date: ~D[2026-07-20]},
      actor: actor
    )
    |> Ash.create!()

    assert {:error, %Ash.Error.Invalid{}} =
             Meeting
             |> Ash.Changeset.for_create(
               :create,
               %{group_id: group.id, week_date: ~D[2026-07-20]},
               actor: actor
             )
             |> Ash.create()
  end

  test "the same membership cannot have two attendance rows for the same meeting" do
    actor = admin_actor()
    group = create_group!(actor)
    membership = create_membership!(actor, group)

    meeting =
      Meeting
      |> Ash.Changeset.for_create(:create, %{group_id: group.id, week_date: ~D[2026-07-20]},
        actor: actor
      )
      |> Ash.create!()

    assert {:error, %Ash.Error.Invalid{}} =
             Attendance
             |> Ash.Changeset.for_create(
               :create,
               %{meeting_id: meeting.id, profile_id: membership.profile_id},
               actor: actor
             )
             |> Ash.create()
  end

  test "get_or_create_current creates the meeting for the current week on first call" do
    actor = admin_actor()
    group = create_group!(actor)
    create_membership!(actor, group)

    assert {:ok, meeting} =
             Meeting
             |> Ash.ActionInput.for_action(:get_or_create_current, %{group_id: group.id},
               actor: actor
             )
             |> Ash.run_action()

    assert meeting.group_id == group.id
    assert meeting.week_date == Date.beginning_of_week(SgAdmin.LocalDate.today())

    attendances = Ash.load!(meeting, [:attendances], actor: actor).attendances
    assert length(attendances) == 1
  end

  test "get_or_create_current returns the existing meeting on subsequent calls, without duplicating attendances" do
    actor = admin_actor()
    group = create_group!(actor)
    create_membership!(actor, group)

    {:ok, first} =
      Meeting
      |> Ash.ActionInput.for_action(:get_or_create_current, %{group_id: group.id}, actor: actor)
      |> Ash.run_action()

    {:ok, second} =
      Meeting
      |> Ash.ActionInput.for_action(:get_or_create_current, %{group_id: group.id}, actor: actor)
      |> Ash.run_action()

    assert first.id == second.id

    all_meetings =
      Meeting
      |> Ash.Query.filter(group_id == ^group.id)
      |> Ash.read!(actor: actor)

    assert length(all_meetings) == 1

    attendances = Ash.load!(second, [:attendances], actor: actor).attendances
    assert length(attendances) == 1
  end

  test "get_or_create_current with an explicit week_date creates a meeting for that week, not the current one" do
    actor = admin_actor()
    group = create_group!(actor)
    other_week = Date.add(Date.beginning_of_week(SgAdmin.LocalDate.today()), -14)

    assert {:ok, meeting} =
             Meeting
             |> Ash.ActionInput.for_action(
               :get_or_create_current,
               %{group_id: group.id, week_date: other_week},
               actor: actor
             )
             |> Ash.run_action()

    assert meeting.week_date == other_week
    refute meeting.week_date == Date.beginning_of_week(SgAdmin.LocalDate.today())
  end

  test "get_or_create_current with an explicit week_date returns the existing meeting for that week, without duplicating it" do
    actor = admin_actor()
    group = create_group!(actor)

    {:ok, first} =
      Meeting
      |> Ash.ActionInput.for_action(
        :get_or_create_current,
        %{group_id: group.id, week_date: ~D[2026-07-20]},
        actor: actor
      )
      |> Ash.run_action()

    {:ok, second} =
      Meeting
      |> Ash.ActionInput.for_action(
        :get_or_create_current,
        %{group_id: group.id, week_date: ~D[2026-07-22]},
        actor: actor
      )
      |> Ash.run_action()

    assert first.id == second.id

    all_meetings =
      Meeting
      |> Ash.Query.filter(group_id == ^group.id)
      |> Ash.read!(actor: actor)

    assert length(all_meetings) == 1
  end

  test "setting a status stamps who marked it and when, from the actor's profile" do
    admin = admin_actor()
    group = create_group!(admin)
    {supervisor, supervisor_profile} = actor_with_profile!("Supervisor")
    assign_leader!(admin, group, supervisor_profile)
    membership = create_membership!(admin, group)

    {:ok, meeting} =
      Meeting
      |> Ash.ActionInput.for_action(:get_or_create_current, %{group_id: group.id}, actor: admin)
      |> Ash.run_action()

    attendance =
      Attendance
      |> Ash.Query.filter(meeting_id == ^meeting.id and profile_id == ^membership.profile_id)
      |> Ash.read_one!(actor: admin)

    assert is_nil(attendance.marked_by_profile_id)
    assert is_nil(attendance.marked_at)

    updated =
      SgAdmin.Groups.set_attendance_status!(attendance, %{status: :present}, actor: supervisor)

    assert updated.marked_by_profile_id == supervisor_profile.id
    assert %DateTime{} = updated.marked_at
  end

  test "any leader of the group can mark attendance, a plain member cannot" do
    admin = admin_actor()
    group = create_group!(admin)
    {first, first_profile} = actor_with_profile!("Líder 1")
    assign_leader!(admin, group, first_profile, :leader)
    {second, second_profile} = actor_with_profile!("Líder 2")
    assign_leader!(admin, group, second_profile, :leader)
    {member, member_profile} = actor_with_profile!("Miembro")
    assign_leader!(admin, group, member_profile, :member)
    membership = create_membership!(admin, group)

    {:ok, meeting} =
      Meeting
      |> Ash.ActionInput.for_action(:get_or_create_current, %{group_id: group.id}, actor: admin)
      |> Ash.run_action()

    attendance =
      Attendance
      |> Ash.Query.filter(meeting_id == ^meeting.id and profile_id == ^membership.profile_id)
      |> Ash.read_one!(actor: admin)

    assert {:error, %Ash.Error.Forbidden{}} =
             SgAdmin.Groups.set_attendance_status(attendance, %{status: :present}, actor: member)

    for leader <- [first, second] do
      assert %Attendance{status: :present} =
               SgAdmin.Groups.set_attendance_status!(attendance, %{status: :present},
                 actor: leader
               )
    end
  end

  test "a status change with no actor (seeds, system) leaves the marker blank" do
    admin = admin_actor()
    group = create_group!(admin)
    membership = create_membership!(admin, group)

    {:ok, meeting} =
      Meeting
      |> Ash.ActionInput.for_action(:get_or_create_current, %{group_id: group.id}, actor: admin)
      |> Ash.run_action()

    attendance =
      Attendance
      |> Ash.Query.filter(meeting_id == ^meeting.id and profile_id == ^membership.profile_id)
      |> Ash.read_one!(actor: admin)

    updated =
      attendance
      |> Ash.Changeset.for_update(:set_status, %{status: :present}, authorize?: false)
      |> Ash.update!()

    assert is_nil(updated.marked_by_profile_id)
    assert is_nil(updated.marked_at)
  end

  describe "MeetingAttendanceGroup" do
    test "creating a meeting auto-attaches its own group as an attendance source" do
      actor = admin_actor()
      group = create_group!(actor)
      create_membership!(actor, group)

      meeting =
        Meeting
        |> Ash.Changeset.for_create(:create, %{group_id: group.id, week_date: ~D[2026-07-20]},
          actor: actor
        )
        |> Ash.create!()

      attached_groups =
        MeetingAttendanceGroup
        |> Ash.Query.filter(meeting_id == ^meeting.id)
        |> Ash.read!(actor: actor)

      assert [%MeetingAttendanceGroup{group_id: group_id}] = attached_groups
      assert group_id == group.id
    end

    test "attaching a second group generates attendances for that group too, without touching the first" do
      actor = admin_actor()
      service = create_group!(actor, name: "Culto")
      mentoring = create_group!(actor, name: "Mentoria")
      mentoring_membership = create_membership!(actor, mentoring)

      meeting =
        Meeting
        |> Ash.Changeset.for_create(:create, %{group_id: service.id, week_date: ~D[2026-07-20]},
          actor: actor
        )
        |> Ash.create!()

      MeetingAttendanceGroup
      |> Ash.Changeset.for_create(:create, %{meeting_id: meeting.id, group_id: mentoring.id},
        actor: actor
      )
      |> Ash.create!()

      attendances = Ash.load!(meeting, [:attendances], actor: actor).attendances

      assert length(attendances) == 1
      assert [%Attendance{profile_id: profile_id}] = attendances
      assert profile_id == mentoring_membership.profile_id
    end

    test "a meeting can have multiple attendance groups, each contributing its own roster" do
      actor = admin_actor()
      service = create_group!(actor, name: "Culto")
      mentoring_a = create_group!(actor, name: "Mentoria A")
      mentoring_b = create_group!(actor, name: "Mentoria B")

      membership_a = create_membership!(actor, mentoring_a)
      membership_b = create_membership!(actor, mentoring_b)

      meeting =
        Meeting
        |> Ash.Changeset.for_create(:create, %{group_id: service.id, week_date: ~D[2026-07-20]},
          actor: actor
        )
        |> Ash.create!()

      for group <- [mentoring_a, mentoring_b] do
        MeetingAttendanceGroup
        |> Ash.Changeset.for_create(:create, %{meeting_id: meeting.id, group_id: group.id},
          actor: actor
        )
        |> Ash.create!()
      end

      attendances = Ash.load!(meeting, [:attendances], actor: actor).attendances
      profile_ids = Enum.map(attendances, & &1.profile_id)

      assert length(attendances) == 2
      assert membership_a.profile_id in profile_ids
      assert membership_b.profile_id in profile_ids
    end

    test "a meeting_attendance_group cannot be created twice for the same meeting+group pair" do
      actor = admin_actor()
      service = create_group!(actor, name: "Culto")
      mentoring = create_group!(actor, name: "Mentoria")

      meeting =
        Meeting
        |> Ash.Changeset.for_create(:create, %{group_id: service.id, week_date: ~D[2026-07-20]},
          actor: actor
        )
        |> Ash.create!()

      MeetingAttendanceGroup
      |> Ash.Changeset.for_create(:create, %{meeting_id: meeting.id, group_id: mentoring.id},
        actor: actor
      )
      |> Ash.create!()

      assert {:error, %Ash.Error.Invalid{}} =
               MeetingAttendanceGroup
               |> Ash.Changeset.for_create(
                 :create,
                 %{meeting_id: meeting.id, group_id: mentoring.id},
                 actor: actor
               )
               |> Ash.create()
    end

    test "a leader of the meeting's organizing group can attach an unrelated group" do
      admin = admin_actor()
      {leader_user, leader_profile} = actor_with_profile!("Encargado Culto")
      service = create_group!(admin, name: "Culto")
      assign_leader!(admin, service, leader_profile)
      mentoring = create_group!(admin, name: "Mentoria")

      meeting =
        Meeting
        |> Ash.Changeset.for_create(:create, %{group_id: service.id, week_date: ~D[2026-07-20]},
          actor: admin
        )
        |> Ash.create!()

      assert {:ok, _} =
               MeetingAttendanceGroup
               |> Ash.Changeset.for_create(
                 :create,
                 %{meeting_id: meeting.id, group_id: mentoring.id},
                 actor: leader_user
               )
               |> Ash.create()
    end

    test "a leader who only manages the attached group, not the organizing group, cannot attach it" do
      admin = admin_actor()
      service = create_group!(admin, name: "Culto")
      {mentor_user, mentor_profile} = actor_with_profile!("Mentor")
      mentoring = create_group!(admin, name: "Mentoria")
      assign_leader!(admin, mentoring, mentor_profile)

      meeting =
        Meeting
        |> Ash.Changeset.for_create(:create, %{group_id: service.id, week_date: ~D[2026-07-20]},
          actor: admin
        )
        |> Ash.create!()

      assert {:error, %Ash.Error.Forbidden{}} =
               MeetingAttendanceGroup
               |> Ash.Changeset.for_create(
                 :create,
                 %{meeting_id: meeting.id, group_id: mentoring.id},
                 actor: mentor_user
               )
               |> Ash.create()
    end
  end
end
