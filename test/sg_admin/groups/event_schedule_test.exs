defmodule SgAdmin.Groups.EventScheduleTest do
  @moduledoc """
  Covers `EventSchedule`'s bulk auto-attach behavior: generating this week's
  `Meeting` for the schedule's organizing group and attaching every
  descendant group matching `reporting_group_type_id`, at any depth,
  without touching unrelated branches or non-matching types. The scheduled
  cron itself isn't exercised here — only the `generate_scheduled_meeting`
  action it triggers, invoked directly.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}

  alias SgAdmin.Groups.{
    EventSchedule,
    Group,
    GroupType,
    Meeting,
    MeetingAttendanceGroup,
    MeetingAttendanceTitle,
    Membership,
    Organization,
    ProfileTitle,
    Title
  }

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp actor_with_profile!(name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})
    {user, profile}
  end

  defp create_organization!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
    |> Ash.create!()
  end

  defp create_group_type!(actor, org_id, name) do
    GroupType
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org_id}, actor: actor)
    |> Ash.create!()
  end

  defp create_group!(actor, opts) do
    attrs = %{
      name: Keyword.fetch!(opts, :name),
      organization_id: Keyword.fetch!(opts, :organization_id),
      parent_id: Keyword.get(opts, :parent_id),
      group_type_id: Keyword.get(opts, :group_type_id)
    }

    Group
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  defp create_title!(actor, org_id, name) do
    Title
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org_id}, actor: actor)
    |> Ash.create!()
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

  defp create_membership!(actor, group) do
    user = Ash.Seed.seed!(User, %{email: "profile-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Miembro", user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(:create, %{profile_id: profile.id, group_id: group.id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp create_event_schedule!(actor, opts) do
    attrs = %{
      group_id: Keyword.fetch!(opts, :group_id),
      reporting_group_type_id: Keyword.fetch!(opts, :reporting_group_type_id),
      weekday: Keyword.get(opts, :weekday, Date.utc_today() |> Date.day_of_week())
    }

    EventSchedule
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  defp generate!(event_schedule, actor) do
    event_schedule
    |> Ash.Changeset.for_update(:generate_scheduled_meeting, %{}, actor: actor)
    |> Ash.update!()
  end

  defp attendance_group_ids(meeting, actor) do
    MeetingAttendanceGroup
    |> Ash.Query.filter(meeting_id == ^meeting.id)
    |> Ash.read!(actor: actor)
    |> Enum.map(& &1.group_id)
  end

  test "attaches every descendant group matching the reporting type, at any depth" do
    admin = admin_actor()
    org = create_organization!(admin)
    mentoria_type = create_group_type!(admin, org.id, "Mentoria")

    culto = create_group!(admin, name: "Culto", organization_id: org.id)

    red = create_group!(admin, name: "Red Norte", organization_id: org.id, parent_id: culto.id)

    mentor_directo =
      create_group!(admin,
        name: "Mentoria Directa",
        organization_id: org.id,
        parent_id: culto.id,
        group_type_id: mentoria_type.id
      )

    mentor_nieto =
      create_group!(admin,
        name: "Mentoria Nieta",
        organization_id: org.id,
        parent_id: red.id,
        group_type_id: mentoria_type.id
      )

    schedule =
      create_event_schedule!(admin, group_id: culto.id, reporting_group_type_id: mentoria_type.id)

    generated = generate!(schedule, admin)
    assert generated.id == schedule.id

    [meeting] = Meeting |> Ash.Query.filter(group_id == ^culto.id) |> Ash.read!(actor: admin)

    attached = attendance_group_ids(meeting, admin)

    assert culto.id in attached
    assert mentor_directo.id in attached
    assert mentor_nieto.id in attached
    refute red.id in attached
  end

  test "does not attach a descendant group of a non-matching type" do
    admin = admin_actor()
    org = create_organization!(admin)
    mentoria_type = create_group_type!(admin, org.id, "Mentoria")
    ministerio_type = create_group_type!(admin, org.id, "Ministerio")

    culto = create_group!(admin, name: "Culto", organization_id: org.id)

    ministerio =
      create_group!(admin,
        name: "Ministerio de Alabanza",
        organization_id: org.id,
        parent_id: culto.id,
        group_type_id: ministerio_type.id
      )

    schedule =
      create_event_schedule!(admin, group_id: culto.id, reporting_group_type_id: mentoria_type.id)

    generate!(schedule, admin)

    [meeting] = Meeting |> Ash.Query.filter(group_id == ^culto.id) |> Ash.read!(actor: admin)
    attached = attendance_group_ids(meeting, admin)

    refute ministerio.id in attached
  end

  test "does not attach a matching-type group outside the organizing group's subtree" do
    admin = admin_actor()
    org = create_organization!(admin)
    mentoria_type = create_group_type!(admin, org.id, "Mentoria")

    culto = create_group!(admin, name: "Culto", organization_id: org.id)
    otro_culto = create_group!(admin, name: "Otro Culto", organization_id: org.id)

    unrelated_mentoria =
      create_group!(admin,
        name: "Mentoria Ajena",
        organization_id: org.id,
        parent_id: otro_culto.id,
        group_type_id: mentoria_type.id
      )

    schedule =
      create_event_schedule!(admin, group_id: culto.id, reporting_group_type_id: mentoria_type.id)

    generate!(schedule, admin)

    [meeting] = Meeting |> Ash.Query.filter(group_id == ^culto.id) |> Ash.read!(actor: admin)
    attached = attendance_group_ids(meeting, admin)

    refute unrelated_mentoria.id in attached
  end

  test "running generation twice in the same week is idempotent" do
    admin = admin_actor()
    org = create_organization!(admin)
    mentoria_type = create_group_type!(admin, org.id, "Mentoria")

    culto = create_group!(admin, name: "Culto", organization_id: org.id)

    mentoria =
      create_group!(admin,
        name: "Mentoria",
        organization_id: org.id,
        parent_id: culto.id,
        group_type_id: mentoria_type.id
      )

    schedule =
      create_event_schedule!(admin, group_id: culto.id, reporting_group_type_id: mentoria_type.id)

    generate!(schedule, admin)
    generate!(schedule, admin)

    meetings = Meeting |> Ash.Query.filter(group_id == ^culto.id) |> Ash.read!(actor: admin)
    assert length(meetings) == 1

    [meeting] = meetings
    attached = attendance_group_ids(meeting, admin)

    assert Enum.count(attached, &(&1 == mentoria.id)) == 1
  end

  test "a group created after the first run is picked up on the next run, not retroactively" do
    admin = admin_actor()
    org = create_organization!(admin)
    mentoria_type = create_group_type!(admin, org.id, "Mentoria")

    culto = create_group!(admin, name: "Culto", organization_id: org.id)

    schedule =
      create_event_schedule!(admin, group_id: culto.id, reporting_group_type_id: mentoria_type.id)

    generate!(schedule, admin)

    [meeting] = Meeting |> Ash.Query.filter(group_id == ^culto.id) |> Ash.read!(actor: admin)
    assert attendance_group_ids(meeting, admin) == [culto.id]

    new_mentoria =
      create_group!(admin,
        name: "Mentoria Nueva",
        organization_id: org.id,
        parent_id: culto.id,
        group_type_id: mentoria_type.id
      )

    generate!(schedule, admin)

    attached = attendance_group_ids(meeting, admin)
    assert new_mentoria.id in attached
  end

  test "attaching a matching group generates attendance rows for its active memberships" do
    admin = admin_actor()
    org = create_organization!(admin)
    mentoria_type = create_group_type!(admin, org.id, "Mentoria")

    culto = create_group!(admin, name: "Culto", organization_id: org.id)

    mentoria =
      create_group!(admin,
        name: "Mentoria",
        organization_id: org.id,
        parent_id: culto.id,
        group_type_id: mentoria_type.id
      )

    membership = create_membership!(admin, mentoria)

    schedule =
      create_event_schedule!(admin, group_id: culto.id, reporting_group_type_id: mentoria_type.id)

    generate!(schedule, admin)

    [meeting] = Meeting |> Ash.Query.filter(group_id == ^culto.id) |> Ash.read!(actor: admin)
    attendances = Ash.load!(meeting, [:attendances], actor: admin).attendances

    assert Enum.any?(attendances, &(&1.profile_id == membership.profile_id))
  end

  test "an event schedule cannot be created twice for the same group and weekday" do
    admin = admin_actor()
    org = create_organization!(admin)
    mentoria_type = create_group_type!(admin, org.id, "Mentoria")
    culto = create_group!(admin, name: "Culto", organization_id: org.id)

    create_event_schedule!(admin,
      group_id: culto.id,
      reporting_group_type_id: mentoria_type.id,
      weekday: 7
    )

    assert {:error, %Ash.Error.Invalid{}} =
             EventSchedule
             |> Ash.Changeset.for_create(
               :create,
               %{group_id: culto.id, reporting_group_type_id: mentoria_type.id, weekday: 7},
               actor: admin
             )
             |> Ash.create()
  end

  test "a coordinator of the organizing group can create an event schedule for it" do
    admin = admin_actor()
    org = create_organization!(admin)
    mentoria_type = create_group_type!(admin, org.id, "Mentoria")
    culto = create_group!(admin, name: "Culto", organization_id: org.id)

    {coordinator_user, coordinator_profile} = actor_with_profile!("Coordinador Culto")

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: culto.id, profile_id: coordinator_profile.id, role: :coordinator},
      actor: admin
    )
    |> Ash.create!()

    assert {:ok, _} =
             EventSchedule
             |> Ash.Changeset.for_create(
               :create,
               %{group_id: culto.id, reporting_group_type_id: mentoria_type.id, weekday: 7},
               actor: coordinator_user
             )
             |> Ash.create()
  end

  test "a leader of the organizing group cannot create an event schedule for it" do
    admin = admin_actor()
    org = create_organization!(admin)
    mentoria_type = create_group_type!(admin, org.id, "Mentoria")
    culto = create_group!(admin, name: "Culto", organization_id: org.id)

    {leader_user, leader_profile} = actor_with_profile!("Encargado Culto")

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: culto.id, profile_id: leader_profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    assert {:error, %Ash.Error.Forbidden{}} =
             EventSchedule
             |> Ash.Changeset.for_create(
               :create,
               %{group_id: culto.id, reporting_group_type_id: mentoria_type.id, weekday: 7},
               actor: leader_user
             )
             |> Ash.create()
  end

  test "a coordinator who does not manage the organizing group cannot create an event schedule for it" do
    admin = admin_actor()
    org = create_organization!(admin)
    mentoria_type = create_group_type!(admin, org.id, "Mentoria")
    culto = create_group!(admin, name: "Culto", organization_id: org.id)
    other_group = create_group!(admin, name: "Otro Grupo", organization_id: org.id)

    {coordinator_user, coordinator_profile} = actor_with_profile!("Coordinador Ajeno")

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: other_group.id, profile_id: coordinator_profile.id, role: :coordinator},
      actor: admin
    )
    |> Ash.create!()

    assert {:error, %Ash.Error.Forbidden{}} =
             EventSchedule
             |> Ash.Changeset.for_create(
               :create,
               %{group_id: culto.id, reporting_group_type_id: mentoria_type.id, weekday: 7},
               actor: coordinator_user
             )
             |> Ash.create()
  end

  test "a coordinator of an ancestor group can create an event schedule for a descendant" do
    admin = admin_actor()
    org = create_organization!(admin)
    mentoria_type = create_group_type!(admin, org.id, "Mentoria")
    culto = create_group!(admin, name: "Culto", organization_id: org.id)
    red = create_group!(admin, name: "Red Norte", organization_id: org.id, parent_id: culto.id)

    {coordinator_user, coordinator_profile} = actor_with_profile!("Coordinador General")

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: culto.id, profile_id: coordinator_profile.id, role: :coordinator},
      actor: admin
    )
    |> Ash.create!()

    assert {:ok, _} =
             EventSchedule
             |> Ash.Changeset.for_create(
               :create,
               %{group_id: red.id, reporting_group_type_id: mentoria_type.id, weekday: 7},
               actor: coordinator_user
             )
             |> Ash.create()
  end

  test "generation attaches a reporting title's holders at the schedule's scope" do
    admin = admin_actor()
    org = create_organization!(admin)
    culto = create_group!(admin, name: "Culto", organization_id: org.id)
    red = create_group!(admin, name: "Red Norte", organization_id: org.id, parent_id: culto.id)
    otra_red = create_group!(admin, name: "Otra Red", organization_id: org.id, parent_id: culto.id)

    title = create_title!(admin, org.id, "Anciano")

    {_, in_scope_profile} = actor_with_profile!("Juan")
    grant_title!(admin, in_scope_profile.id, title.id, red.id)

    {_, out_of_scope_profile} = actor_with_profile!("Pedro")
    grant_title!(admin, out_of_scope_profile.id, title.id, otra_red.id)

    schedule =
      EventSchedule
      |> Ash.Changeset.for_create(
        :create,
        %{
          group_id: culto.id,
          reporting_title_id: title.id,
          reporting_title_scope_group_id: red.id,
          weekday: Date.utc_today() |> Date.day_of_week()
        },
        actor: admin
      )
      |> Ash.create!()

    generate!(schedule, admin)

    [meeting] = Meeting |> Ash.Query.filter(group_id == ^culto.id) |> Ash.read!(actor: admin)

    assert MeetingAttendanceTitle
           |> Ash.Query.filter(meeting_id == ^meeting.id and title_id == ^title.id)
           |> Ash.exists?(actor: admin)

    attendances = Ash.load!(meeting, [:attendances], actor: admin).attendances
    profile_ids = Enum.map(attendances, & &1.profile_id)

    assert in_scope_profile.id in profile_ids
    refute out_of_scope_profile.id in profile_ids
  end

  test "running title-based generation twice in the same week is idempotent" do
    admin = admin_actor()
    org = create_organization!(admin)
    culto = create_group!(admin, name: "Culto", organization_id: org.id)
    red = create_group!(admin, name: "Red Norte", organization_id: org.id, parent_id: culto.id)
    title = create_title!(admin, org.id, "Anciano")

    schedule =
      EventSchedule
      |> Ash.Changeset.for_create(
        :create,
        %{
          group_id: culto.id,
          reporting_title_id: title.id,
          reporting_title_scope_group_id: red.id,
          weekday: Date.utc_today() |> Date.day_of_week()
        },
        actor: admin
      )
      |> Ash.create!()

    generate!(schedule, admin)
    generate!(schedule, admin)

    [meeting] = Meeting |> Ash.Query.filter(group_id == ^culto.id) |> Ash.read!(actor: admin)

    attached =
      MeetingAttendanceTitle
      |> Ash.Query.filter(meeting_id == ^meeting.id and title_id == ^title.id)
      |> Ash.read!(actor: admin)

    assert length(attached) == 1
  end

  test "an event schedule must declare a reporting group type or a reporting title" do
    admin = admin_actor()
    org = create_organization!(admin)
    culto = create_group!(admin, name: "Culto", organization_id: org.id)

    assert {:error, %Ash.Error.Invalid{}} =
             EventSchedule
             |> Ash.Changeset.for_create(
               :create,
               %{group_id: culto.id, weekday: 7},
               actor: admin
             )
             |> Ash.create()
  end
end
