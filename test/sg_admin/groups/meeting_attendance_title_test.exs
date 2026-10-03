defmodule SgAdmin.Groups.MeetingAttendanceTitleTest do
  @moduledoc """
  Covers `MeetingAttendanceTitle` attaching a `Title`'s holders (at an exact
  `scope_group_id`) to a `Meeting` as an attendance source, authorization
  (only whoever manages the meeting's organizing group may attach/detach),
  and that only profiles granted the title at that specific scope are
  convened — not holders at other scopes.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}

  alias SgAdmin.Groups.{
    Attendance,
    Group,
    Meeting,
    MeetingAttendanceTitle,
    Membership,
    Organization,
    ProfileTitle,
    Title
  }

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp create_organization!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
    |> Ash.create!()
  end

  defp create_group!(actor, org_id, name, opts \\ []) do
    attrs = Map.merge(%{name: name, organization_id: org_id}, Map.new(opts))

    Group
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  defp create_title!(actor, org_id, name) do
    Title
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org_id}, actor: actor)
    |> Ash.create!()
  end

  defp create_profile!(name) do
    user = Ash.Seed.seed!(User, %{email: "profile-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})
  end

  defp grant_title!(actor, profile_id, title_id, scope_group_id) do
    ProfileTitle
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: profile_id, title_id: title_id, scope_group_id: scope_group_id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp create_meeting!(actor, group, week_date \\ ~D[2026-07-20]) do
    Meeting
    |> Ash.Changeset.for_create(:create, %{group_id: group.id, week_date: week_date},
      actor: actor
    )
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

  test "attaching a title generates attendance rows only for profiles holding it at that exact scope" do
    admin = admin_actor()
    org = create_organization!(admin)
    service = create_group!(admin, org.id, "Culto")
    network = create_group!(admin, org.id, "Red Juvenil")
    other_network = create_group!(admin, org.id, "Otra Red")

    title = create_title!(admin, org.id, "Anciano")

    juan = create_profile!("Juan")
    grant_title!(admin, juan.id, title.id, network.id)

    pedro = create_profile!("Pedro")
    grant_title!(admin, pedro.id, title.id, other_network.id)

    maria = create_profile!("Maria")
    grant_title!(admin, maria.id, title.id, nil)

    meeting = create_meeting!(admin, service)

    MeetingAttendanceTitle
    |> Ash.Changeset.for_create(
      :create,
      %{meeting_id: meeting.id, title_id: title.id, scope_group_id: network.id},
      actor: admin
    )
    |> Ash.create!()

    attendances = Ash.load!(meeting, [:attendances], actor: admin).attendances

    assert length(attendances) == 1
    assert [%Attendance{profile_id: profile_id}] = attendances
    assert profile_id == juan.id
  end

  test "a meeting_attendance_title cannot be created twice for the same meeting+title+scope" do
    admin = admin_actor()
    org = create_organization!(admin)
    service = create_group!(admin, org.id, "Culto")
    network = create_group!(admin, org.id, "Red Juvenil")
    title = create_title!(admin, org.id, "Anciano")
    meeting = create_meeting!(admin, service)

    MeetingAttendanceTitle
    |> Ash.Changeset.for_create(
      :create,
      %{meeting_id: meeting.id, title_id: title.id, scope_group_id: network.id},
      actor: admin
    )
    |> Ash.create!()

    assert {:error, %Ash.Error.Invalid{}} =
             MeetingAttendanceTitle
             |> Ash.Changeset.for_create(
               :create,
               %{meeting_id: meeting.id, title_id: title.id, scope_group_id: network.id},
               actor: admin
             )
             |> Ash.create()
  end

  test "a leader who manages the meeting's organizing group can attach a title" do
    admin = admin_actor()
    org = create_organization!(admin)
    service = create_group!(admin, org.id, "Culto")
    network = create_group!(admin, org.id, "Red Juvenil")
    title = create_title!(admin, org.id, "Anciano")

    leader_profile = create_profile!("Lider")
    assign_leader!(admin, service, leader_profile)
    leader = SgAdmin.Accounts.User |> Ash.get!(leader_profile.user_id, actor: admin)

    meeting = create_meeting!(admin, service)

    assert {:ok, _} =
             MeetingAttendanceTitle
             |> Ash.Changeset.for_create(
               :create,
               %{meeting_id: meeting.id, title_id: title.id, scope_group_id: network.id},
               actor: leader
             )
             |> Ash.create()
  end

  test "an actor who does not manage the meeting's organizing group cannot attach a title" do
    admin = admin_actor()
    org = create_organization!(admin)
    service = create_group!(admin, org.id, "Culto")
    other_group = create_group!(admin, org.id, "Otro Grupo")
    network = create_group!(admin, org.id, "Red Juvenil")
    title = create_title!(admin, org.id, "Anciano")

    leader_profile = create_profile!("Lider")
    assign_leader!(admin, other_group, leader_profile)
    leader = SgAdmin.Accounts.User |> Ash.get!(leader_profile.user_id, actor: admin)

    meeting = create_meeting!(admin, service)

    assert {:error, %Ash.Error.Forbidden{}} =
             MeetingAttendanceTitle
             |> Ash.Changeset.for_create(
               :create,
               %{meeting_id: meeting.id, title_id: title.id, scope_group_id: network.id},
               actor: leader
             )
             |> Ash.create()
  end
end
