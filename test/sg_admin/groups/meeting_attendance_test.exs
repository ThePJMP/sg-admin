defmodule SgAdmin.Groups.MeetingAttendanceTest do
  @moduledoc """
  Covers the non-trivial business rules around `Meeting` and `Attendance`
  per PLAN.md: `get_or_create_current` resolving/creating the current
  week's meeting, automatic `Attendance` generation for active members on
  meeting creation, and the unique identities that prevent duplicates.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Attendance, Group, Meeting, Member, Network, Zone}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp create_group!(actor) do
    network =
      Network
      |> Ash.Changeset.for_create(:create, %{name: "Red Norte"}, actor: actor)
      |> Ash.create!()

    zone =
      Zone
      |> Ash.Changeset.for_create(:create, %{name: "Zona 1", network_id: network.id},
        actor: actor
      )
      |> Ash.create!()

    Group
    |> Ash.Changeset.for_create(:create, %{name: "Grupo A", zone_id: zone.id}, actor: actor)
    |> Ash.create!()
  end

  defp create_member!(actor, group, opts \\ []) do
    attrs =
      %{name: "Miembro", group_id: group.id}
      |> Map.merge(Map.new(opts))

    Member
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  test "creating a meeting generates attendances for active members only" do
    actor = admin_actor()
    group = create_group!(actor)
    active_member = create_member!(actor, group)
    inactive_member = create_member!(actor, group, active: false)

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
    assert [%Attendance{member_id: member_id, status: :unmarked}] = attendances
    assert member_id == active_member.id
    refute Enum.any?(attendances, &(&1.member_id == inactive_member.id))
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

  test "the same member cannot have two attendance rows for the same meeting" do
    actor = admin_actor()
    group = create_group!(actor)
    member = create_member!(actor, group)

    meeting =
      Meeting
      |> Ash.Changeset.for_create(:create, %{group_id: group.id, week_date: ~D[2026-07-20]},
        actor: actor
      )
      |> Ash.create!()

    assert {:error, %Ash.Error.Invalid{}} =
             Attendance
             |> Ash.Changeset.for_create(:create, %{meeting_id: meeting.id, member_id: member.id},
               actor: actor
             )
             |> Ash.create()
  end

  test "get_or_create_current creates the meeting for the current week on first call" do
    actor = admin_actor()
    group = create_group!(actor)
    create_member!(actor, group)

    assert {:ok, meeting} =
             Meeting
             |> Ash.ActionInput.for_action(:get_or_create_current, %{group_id: group.id},
               actor: actor
             )
             |> Ash.run_action()

    assert meeting.group_id == group.id
    assert meeting.week_date == Date.beginning_of_week(Date.utc_today())

    attendances = Ash.load!(meeting, [:attendances], actor: actor).attendances
    assert length(attendances) == 1
  end

  test "get_or_create_current returns the existing meeting on subsequent calls, without duplicating attendances" do
    actor = admin_actor()
    group = create_group!(actor)
    create_member!(actor, group)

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
end
