defmodule SgAdmin.Groups.EventTest do
  @moduledoc """
  Covers the unified `Event` resource: one-off events (`is_recurring?:
  false`, `date`/`time`) are purely informational unless `tracks_attendance?`
  is set; recurring events (`is_recurring?: true`, `weekday`) drive the
  `Meeting`/`Attendance` generation machinery the same way the old
  `EventSchedule` did. Both share the same coordinator-recursive
  authorization.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}

  alias SgAdmin.Groups.{
    Event,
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

  defp add_membership!(actor, group_id, profile_id, role \\ :member) do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group_id, profile_id: profile_id, role: role},
      actor: actor
    )
    |> Ash.create!()
  end

  defp create_membership!(actor, group) do
    {_user, profile} = actor_with_profile!("Miembro")
    add_membership!(actor, group.id, profile.id)
  end

  defp create_recurring_event!(actor, opts) do
    attrs = %{
      group_id: Keyword.fetch!(opts, :group_id),
      is_recurring?: true,
      tracks_attendance?: true,
      reporting_group_type_id: Keyword.get(opts, :reporting_group_type_id),
      reporting_title_id: Keyword.get(opts, :reporting_title_id),
      reporting_title_scope_group_id: Keyword.get(opts, :reporting_title_scope_group_id),
      weekday: Keyword.get(opts, :weekday, SgAdmin.LocalDate.today() |> Date.day_of_week())
    }

    Event
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  defp generate!(event, actor) do
    event
    |> Ash.Changeset.for_update(:generate_meeting, %{}, actor: actor)
    |> Ash.update!()
  end

  defp attendance_group_ids(meeting, actor) do
    MeetingAttendanceGroup
    |> Ash.Query.filter(meeting_id == ^meeting.id)
    |> Ash.read!(actor: actor)
    |> Enum.map(& &1.group_id)
  end

  describe "one-off events" do
    test "a coordinator can create a one-off event with title, description, date and time" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)
      {coordinator_user, coordinator_profile} = actor_with_profile!("Coordinador")
      add_membership!(admin, service.id, coordinator_profile.id, :coordinator)

      assert {:ok, event} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: service.id,
                   is_recurring?: false,
                   title: "Retiro de jóvenes",
                   description: "Fin de semana en las montañas",
                   date: ~D[2026-08-15],
                   time: ~T[10:00:00]
                 },
                 actor: coordinator_user
               )
               |> Ash.create()

      assert event.title == "Retiro de jóvenes"
      assert event.description == "Fin de semana en las montañas"
      assert event.date == ~D[2026-08-15]
      assert event.time == ~T[10:00:00]
      assert event.group_id == service.id
      assert event.tracks_attendance? == false
    end

    test "description and time are optional" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      assert {:ok, event} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: service.id,
                   is_recurring?: false,
                   title: "Ayuno",
                   date: ~D[2026-09-01]
                 },
                 actor: admin
               )
               |> Ash.create()

      assert is_nil(event.description)
      assert is_nil(event.time)
    end

    test "a one-off event must declare a date" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      assert {:error, %Ash.Error.Invalid{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{group_id: service.id, is_recurring?: false, title: "Ayuno"},
                 actor: admin
               )
               |> Ash.create()
    end

    test "a one-off event cannot declare a weekday" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      assert {:error, %Ash.Error.Invalid{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: service.id,
                   is_recurring?: false,
                   title: "Ayuno",
                   date: ~D[2026-09-01],
                   weekday: 3
                 },
                 actor: admin
               )
               |> Ash.create()
    end

    test "a coordinator can update and destroy an event they created" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)
      {coordinator_user, coordinator_profile} = actor_with_profile!("Coordinador")
      add_membership!(admin, service.id, coordinator_profile.id, :coordinator)

      event =
        Event
        |> Ash.Changeset.for_create(
          :create,
          %{group_id: service.id, is_recurring?: false, title: "Ayuno", date: ~D[2026-09-01]},
          actor: coordinator_user
        )
        |> Ash.create!()

      assert {:ok, updated} =
               event
               |> Ash.Changeset.for_update(:update, %{title: "Ayuno y oración"},
                 actor: coordinator_user
               )
               |> Ash.update()

      assert updated.title == "Ayuno y oración"

      assert :ok =
               updated
               |> Ash.Changeset.for_destroy(:destroy, %{}, actor: coordinator_user)
               |> Ash.destroy()
    end

    test "a leader of the organizing group cannot create an event for it" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)
      {leader_user, leader_profile} = actor_with_profile!("Encargado")
      add_membership!(admin, service.id, leader_profile.id, :leader)

      assert {:error, %Ash.Error.Forbidden{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: service.id,
                   is_recurring?: false,
                   title: "Ayuno",
                   date: ~D[2026-09-01]
                 },
                 actor: leader_user
               )
               |> Ash.create()
    end

    test "a coordinator who does not manage the organizing group cannot create an event for it" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)
      other_group = create_group!(admin, name: "Otro Grupo", organization_id: org.id)
      {coordinator_user, coordinator_profile} = actor_with_profile!("Coordinador Ajeno")
      add_membership!(admin, other_group.id, coordinator_profile.id, :coordinator)

      assert {:error, %Ash.Error.Forbidden{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: service.id,
                   is_recurring?: false,
                   title: "Ayuno",
                   date: ~D[2026-09-01]
                 },
                 actor: coordinator_user
               )
               |> Ash.create()
    end

    test "a coordinator of an ancestor group can create an event for a descendant" do
      admin = admin_actor()
      org = create_organization!(admin)
      network = create_group!(admin, name: "Red", organization_id: org.id)

      service =
        create_group!(admin, name: "Culto", organization_id: org.id, parent_id: network.id)

      {coordinator_user, coordinator_profile} = actor_with_profile!("Coordinador Red")
      add_membership!(admin, network.id, coordinator_profile.id, :coordinator)

      assert {:ok, _} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: service.id,
                   is_recurring?: false,
                   title: "Ayuno",
                   date: ~D[2026-09-01]
                 },
                 actor: coordinator_user
               )
               |> Ash.create()
    end

    test "anyone can read events" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      Event
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: service.id, is_recurring?: false, title: "Ayuno", date: ~D[2026-09-01]},
        actor: admin
      )
      |> Ash.create!()

      {_unrelated_user, _unrelated_profile} = actor_with_profile!("Sin Relación")

      assert [%Event{}] = Ash.read!(Event, authorize?: false)
    end

    test "tracking attendance on a one-off event without a reporting source is rejected" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      assert {:error, %Ash.Error.Invalid{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: service.id,
                   is_recurring?: false,
                   title: "Retiro",
                   date: ~D[2026-09-01],
                   tracks_attendance?: true
                 },
                 actor: admin
               )
               |> Ash.create()
    end

    test "generate_meeting on a one-off tracked event creates a single meeting dated to its own date" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      event =
        Event
        |> Ash.Changeset.for_create(
          :create,
          %{
            group_id: service.id,
            is_recurring?: false,
            title: "Retiro",
            date: ~D[2026-08-17],
            tracks_attendance?: true,
            reporting_group_type_id: mentoring_type.id
          },
          actor: admin
        )
        |> Ash.create!()

      generate!(event, admin)

      [meeting] = Meeting |> Ash.Query.filter(event_id == ^event.id) |> Ash.read!(actor: admin)
      assert meeting.week_date == Date.beginning_of_week(~D[2026-08-17])
    end
  end

  describe "recurring events (formerly EventSchedule)" do
    test "attaches every descendant group matching the reporting type, at any depth" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")

      service = create_group!(admin, name: "Culto", organization_id: org.id)

      network =
        create_group!(admin, name: "Red Norte", organization_id: org.id, parent_id: service.id)

      mentor_direct =
        create_group!(admin,
          name: "Mentoria Directa",
          organization_id: org.id,
          parent_id: service.id,
          group_type_id: mentoring_type.id
        )

      mentor_grandchild =
        create_group!(admin,
          name: "Mentoria Nieta",
          organization_id: org.id,
          parent_id: network.id,
          group_type_id: mentoring_type.id
        )

      event =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_group_type_id: mentoring_type.id
        )

      generated = generate!(event, admin)
      assert generated.id == event.id

      [meeting] = Meeting |> Ash.Query.filter(group_id == ^service.id) |> Ash.read!(actor: admin)

      attached = attendance_group_ids(meeting, admin)

      assert service.id in attached
      assert mentor_direct.id in attached
      assert mentor_grandchild.id in attached
      refute network.id in attached
    end

    test "does not attach a descendant group of a non-matching type" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      ministry_type = create_group_type!(admin, org.id, "Ministerio")

      service = create_group!(admin, name: "Culto", organization_id: org.id)

      ministry =
        create_group!(admin,
          name: "Ministerio de Alabanza",
          organization_id: org.id,
          parent_id: service.id,
          group_type_id: ministry_type.id
        )

      event =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_group_type_id: mentoring_type.id
        )

      generate!(event, admin)

      [meeting] = Meeting |> Ash.Query.filter(group_id == ^service.id) |> Ash.read!(actor: admin)
      attached = attendance_group_ids(meeting, admin)

      refute ministry.id in attached
    end

    test "does not attach a matching-type group outside the organizing group's subtree" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")

      service = create_group!(admin, name: "Culto", organization_id: org.id)
      other_service = create_group!(admin, name: "Otro Culto", organization_id: org.id)

      unrelated_mentoring =
        create_group!(admin,
          name: "Mentoria Ajena",
          organization_id: org.id,
          parent_id: other_service.id,
          group_type_id: mentoring_type.id
        )

      event =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_group_type_id: mentoring_type.id
        )

      generate!(event, admin)

      [meeting] = Meeting |> Ash.Query.filter(group_id == ^service.id) |> Ash.read!(actor: admin)
      attached = attendance_group_ids(meeting, admin)

      refute unrelated_mentoring.id in attached
    end

    test "running generation twice in the same week is idempotent" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")

      service = create_group!(admin, name: "Culto", organization_id: org.id)

      mentoring =
        create_group!(admin,
          name: "Mentoria",
          organization_id: org.id,
          parent_id: service.id,
          group_type_id: mentoring_type.id
        )

      event =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_group_type_id: mentoring_type.id
        )

      generate!(event, admin)
      generate!(event, admin)

      meetings = Meeting |> Ash.Query.filter(group_id == ^service.id) |> Ash.read!(actor: admin)
      assert length(meetings) == 1

      [meeting] = meetings
      attached = attendance_group_ids(meeting, admin)

      assert Enum.count(attached, &(&1 == mentoring.id)) == 1
    end

    test "a group created after the first run is picked up on the next run, not retroactively" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")

      service = create_group!(admin, name: "Culto", organization_id: org.id)

      event =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_group_type_id: mentoring_type.id
        )

      generate!(event, admin)

      [meeting] = Meeting |> Ash.Query.filter(group_id == ^service.id) |> Ash.read!(actor: admin)
      assert attendance_group_ids(meeting, admin) == [service.id]

      new_mentoring =
        create_group!(admin,
          name: "Mentoria Nueva",
          organization_id: org.id,
          parent_id: service.id,
          group_type_id: mentoring_type.id
        )

      generate!(event, admin)

      attached = attendance_group_ids(meeting, admin)
      assert new_mentoring.id in attached
    end

    test "attaching a matching group generates attendance rows for its active memberships" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")

      service = create_group!(admin, name: "Culto", organization_id: org.id)

      mentoring =
        create_group!(admin,
          name: "Mentoria",
          organization_id: org.id,
          parent_id: service.id,
          group_type_id: mentoring_type.id
        )

      membership = create_membership!(admin, mentoring)

      event =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_group_type_id: mentoring_type.id
        )

      generate!(event, admin)

      [meeting] = Meeting |> Ash.Query.filter(group_id == ^service.id) |> Ash.read!(actor: admin)
      attendances = Ash.load!(meeting, [:attendances], actor: admin).attendances

      assert Enum.any?(attendances, &(&1.profile_id == membership.profile_id))
    end

    test "a recurring event cannot be created twice for the same group and weekday" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      create_recurring_event!(admin,
        group_id: service.id,
        reporting_group_type_id: mentoring_type.id,
        weekday: 7
      )

      assert {:error, %Ash.Error.Invalid{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: service.id,
                   is_recurring?: true,
                   tracks_attendance?: true,
                   reporting_group_type_id: mentoring_type.id,
                   weekday: 7
                 },
                 actor: admin
               )
               |> Ash.create()
    end

    test "a coordinator of the organizing group can create a recurring event for it" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      {coordinator_user, coordinator_profile} = actor_with_profile!("Coordinador Culto")
      add_membership!(admin, service.id, coordinator_profile.id, :coordinator)

      assert {:ok, _} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: service.id,
                   is_recurring?: true,
                   tracks_attendance?: true,
                   reporting_group_type_id: mentoring_type.id,
                   weekday: 7
                 },
                 actor: coordinator_user
               )
               |> Ash.create()
    end

    test "a leader of the organizing group cannot create a recurring event for it" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      {leader_user, leader_profile} = actor_with_profile!("Encargado Culto")
      add_membership!(admin, service.id, leader_profile.id, :leader)

      assert {:error, %Ash.Error.Forbidden{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: service.id,
                   is_recurring?: true,
                   tracks_attendance?: true,
                   reporting_group_type_id: mentoring_type.id,
                   weekday: 7
                 },
                 actor: leader_user
               )
               |> Ash.create()
    end

    test "generation attaches a reporting title's holders at the event's scope" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      network =
        create_group!(admin, name: "Red Norte", organization_id: org.id, parent_id: service.id)

      other_network =
        create_group!(admin, name: "Otra Red", organization_id: org.id, parent_id: service.id)

      title = create_title!(admin, org.id, "Anciano")

      {_, in_scope_profile} = actor_with_profile!("Juan")
      grant_title!(admin, in_scope_profile.id, title.id, network.id)

      {_, out_of_scope_profile} = actor_with_profile!("Pedro")
      grant_title!(admin, out_of_scope_profile.id, title.id, other_network.id)

      event =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_title_id: title.id,
          reporting_title_scope_group_id: network.id
        )

      generate!(event, admin)

      [meeting] = Meeting |> Ash.Query.filter(group_id == ^service.id) |> Ash.read!(actor: admin)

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
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      network =
        create_group!(admin, name: "Red Norte", organization_id: org.id, parent_id: service.id)

      title = create_title!(admin, org.id, "Anciano")

      event =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_title_id: title.id,
          reporting_title_scope_group_id: network.id
        )

      generate!(event, admin)
      generate!(event, admin)

      [meeting] = Meeting |> Ash.Query.filter(group_id == ^service.id) |> Ash.read!(actor: admin)

      attached =
        MeetingAttendanceTitle
        |> Ash.Query.filter(meeting_id == ^meeting.id and title_id == ^title.id)
        |> Ash.read!(actor: admin)

      assert length(attached) == 1
    end

    test "a tracked recurring event must declare a reporting group type or a reporting title" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      assert {:error, %Ash.Error.Invalid{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: service.id,
                   is_recurring?: true,
                   tracks_attendance?: true,
                   weekday: 7
                 },
                 actor: admin
               )
               |> Ash.create()
    end

    test "a recurring event without tracking does not require a reporting source" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      assert {:ok, event} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{group_id: service.id, is_recurring?: true, weekday: 7},
                 actor: admin
               )
               |> Ash.create()

      assert event.tracks_attendance? == false
    end

    test "two tracked recurring events on the same group get independent Meetings even when their generated weeks coincide" do
      # Meeting's identity is [group_id, week_date, event_id] — "Culto"
      # (weekday 7) and "Oración" (weekday 3) both belong to the same
      # organizing group and both fall within the same calendar week, but
      # each generate_meeting call creates its own Meeting scoped to its
      # own event_id instead of colliding on group_id+week_date alone.
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      service_event =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_group_type_id: mentoring_type.id,
          weekday: 7
        )

      prayer_event =
        create_recurring_event!(admin,
          group_id: service.id,
          reporting_group_type_id: mentoring_type.id,
          weekday: 3
        )

      generate!(service_event, admin)
      generate!(prayer_event, admin)

      meetings = Meeting |> Ash.Query.filter(group_id == ^service.id) |> Ash.read!(actor: admin)

      assert length(meetings) == 2

      assert Enum.map(meetings, & &1.event_id) |> Enum.sort() ==
               Enum.sort([service_event.id, prayer_event.id])
    end
  end

  describe "organization-scoped events" do
    test "an admin can create a recurring event scoped to the organization instead of a group" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")

      assert {:ok, event} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   organization_id: org.id,
                   is_recurring?: true,
                   tracks_attendance?: true,
                   reporting_group_type_id: mentoring_type.id,
                   weekday: 7
                 },
                 actor: admin
               )
               |> Ash.create()

      assert event.organization_id == org.id
      assert is_nil(event.group_id)
    end

    test "a coordinator (non-admin) cannot create an organization-scoped event" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")

      {coordinator_user, coordinator_profile} = actor_with_profile!("Coordinador")
      add_membership!(admin, service.id, coordinator_profile.id, :coordinator)

      assert {:error, %Ash.Error.Forbidden{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   organization_id: org.id,
                   is_recurring?: true,
                   tracks_attendance?: true,
                   reporting_group_type_id: mentoring_type.id,
                   weekday: 7
                 },
                 actor: coordinator_user
               )
               |> Ash.create()
    end

    test "an event cannot declare both a group and an organization" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)

      assert {:error, %Ash.Error.Invalid{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: service.id,
                   organization_id: org.id,
                   is_recurring?: true,
                   weekday: 7
                 },
                 actor: admin
               )
               |> Ash.create()
    end

    test "an event cannot declare neither a group nor an organization" do
      admin = admin_actor()

      assert {:error, %Ash.Error.Invalid{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{is_recurring?: true, weekday: 7},
                 actor: admin
               )
               |> Ash.create()
    end

    test "two organization-scoped events can share the same weekday" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")

      Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          organization_id: org.id,
          is_recurring?: true,
          tracks_attendance?: true,
          reporting_group_type_id: mentoring_type.id,
          weekday: 7
        },
        actor: admin
      )
      |> Ash.create!()

      assert {:ok, _} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   organization_id: org.id,
                   is_recurring?: true,
                   tracks_attendance?: true,
                   reporting_group_type_id: mentoring_type.id,
                   weekday: 7
                 },
                 actor: admin
               )
               |> Ash.create()
    end

    test "a group-scoped and an organization-scoped event can share the same weekday" do
      admin = admin_actor()
      org = create_organization!(admin)
      service = create_group!(admin, name: "Culto", organization_id: org.id)
      mentoring_type = create_group_type!(admin, org.id, "Mentoria")

      create_recurring_event!(admin,
        group_id: service.id,
        reporting_group_type_id: mentoring_type.id,
        weekday: 7
      )

      assert {:ok, _} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   organization_id: org.id,
                   is_recurring?: true,
                   tracks_attendance?: true,
                   reporting_group_type_id: mentoring_type.id,
                   weekday: 7
                 },
                 actor: admin
               )
               |> Ash.create()
    end

    test "rolls up attendance from descendant groups across independent root groups" do
      admin = admin_actor()
      org = create_organization!(admin)
      small_type = create_group_type!(admin, org.id, "Grupo pequeño")

      network_north = create_group!(admin, name: "Red Norte", organization_id: org.id)
      network_sur = create_group!(admin, name: "Red Sur", organization_id: org.id)

      olivos =
        create_group!(admin,
          name: "Los Olivos",
          organization_id: org.id,
          parent_id: network_north.id,
          group_type_id: small_type.id
        )

      girasoles =
        create_group!(admin,
          name: "Girasoles",
          organization_id: org.id,
          parent_id: network_sur.id,
          group_type_id: small_type.id
        )

      {_north_user, north_profile} = actor_with_profile!("Miembro Norte")
      {_sur_user, sur_profile} = actor_with_profile!("Miembro Sur")
      add_membership!(admin, olivos.id, north_profile.id)
      add_membership!(admin, girasoles.id, sur_profile.id)

      event =
        Event
        |> Ash.Changeset.for_create(
          :create,
          %{
            organization_id: org.id,
            is_recurring?: true,
            tracks_attendance?: true,
            reporting_group_type_id: small_type.id,
            weekday: SgAdmin.LocalDate.today() |> Date.day_of_week()
          },
          actor: admin
        )
        |> Ash.create!()

      event = generate!(event, admin)

      meeting =
        Meeting
        |> Ash.Query.filter(event_id == ^event.id)
        |> Ash.read_one!(actor: admin)

      assert meeting.organization_id == org.id
      assert is_nil(meeting.group_id)

      assert attendance_group_ids(meeting, admin) |> Enum.sort() ==
               Enum.sort([olivos.id, girasoles.id])

      assert SgAdmin.Groups.EventScope.attendee_group_ids(event, admin) |> Enum.sort() ==
               Enum.sort([olivos.id, girasoles.id])

      report = SgAdmin.Groups.EventAttendanceReport.by_member(event, admin)
      report_names = report.rows |> Enum.map(& &1.membership.profile.name) |> Enum.sort()

      assert report_names == ["Miembro Norte", "Miembro Sur"]
    end

    test "a group under one root discovers the shared organization-scoped event" do
      admin = admin_actor()
      org = create_organization!(admin)
      small_type = create_group_type!(admin, org.id, "Grupo pequeño")
      network_north = create_group!(admin, name: "Red Norte", organization_id: org.id)

      olivos =
        create_group!(admin,
          name: "Los Olivos",
          organization_id: org.id,
          parent_id: network_north.id,
          group_type_id: small_type.id
        )

      event =
        Event
        |> Ash.Changeset.for_create(
          :create,
          %{
            organization_id: org.id,
            is_recurring?: true,
            tracks_attendance?: true,
            reporting_group_type_id: small_type.id,
            weekday: 7
          },
          actor: admin
        )
        |> Ash.create!()

      assert [found] =
               SgAdmin.Groups.Queries.AncestorSharedEventByType.find_with_org_fallback(
                 olivos.parent_id,
                 olivos.group_type_id,
                 olivos.organization_id
               )

      assert found.id == event.id
    end
  end

  describe "defines_presence?" do
    test "a second active presence-defining event for the same group type in the same org is rejected" do
      admin = admin_actor()
      org = create_organization!(admin)
      small = create_group_type!(admin, org.id, "Grupo pequeño")
      network = create_group!(admin, name: "Red Norte", organization_id: org.id)

      _service =
        Event
        |> Ash.Changeset.for_create(
          :create,
          %{
            group_id: network.id,
            is_recurring?: true,
            tracks_attendance?: true,
            defines_presence?: true,
            reporting_group_type_id: small.id,
            weekday: 7
          },
          actor: admin
        )
        |> Ash.create!()

      assert {:error, %Ash.Error.Invalid{} = error} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   organization_id: org.id,
                   is_recurring?: true,
                   tracks_attendance?: true,
                   defines_presence?: true,
                   reporting_group_type_id: small.id,
                   weekday: 3
                 },
                 actor: admin
               )
               |> Ash.create()

      assert Exception.message(error) =~ "define presencia"
    end

    test "a presence-defining event for a different group type is allowed" do
      admin = admin_actor()
      org = create_organization!(admin)
      small = create_group_type!(admin, org.id, "Grupo pequeño")
      mentoring = create_group_type!(admin, org.id, "Mentoría")
      network = create_group!(admin, name: "Red Norte", organization_id: org.id)

      make = fn type_id, weekday ->
        Event
        |> Ash.Changeset.for_create(
          :create,
          %{
            group_id: network.id,
            is_recurring?: true,
            tracks_attendance?: true,
            defines_presence?: true,
            reporting_group_type_id: type_id,
            weekday: weekday
          },
          actor: admin
        )
        |> Ash.create!()
      end

      assert %Event{defines_presence?: true} = make.(small.id, 7)
      assert %Event{defines_presence?: true} = make.(mentoring.id, 3)
    end

    test "defines_presence? requires a reporting group type" do
      admin = admin_actor()
      org = create_organization!(admin)
      title = create_title!(admin, org.id, "Anciano")

      assert {:error, %Ash.Error.Invalid{} = error} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   organization_id: org.id,
                   is_recurring?: true,
                   tracks_attendance?: true,
                   defines_presence?: true,
                   reporting_title_id: title.id,
                   weekday: 7
                 },
                 actor: admin
               )
               |> Ash.create()

      assert Exception.message(error) =~ "tipo de grupo"
    end

    test "an archived presence-defining event does not block a new one" do
      admin = admin_actor()
      org = create_organization!(admin)
      small = create_group_type!(admin, org.id, "Grupo pequeño")
      network = create_group!(admin, name: "Red Norte", organization_id: org.id)

      old =
        Event
        |> Ash.Changeset.for_create(
          :create,
          %{
            group_id: network.id,
            is_recurring?: true,
            tracks_attendance?: true,
            defines_presence?: true,
            reporting_group_type_id: small.id,
            weekday: 7
          },
          actor: admin
        )
        |> Ash.create!()

      Ash.destroy!(old, actor: admin)

      assert %Event{} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   organization_id: org.id,
                   is_recurring?: true,
                   tracks_attendance?: true,
                   defines_presence?: true,
                   reporting_group_type_id: small.id,
                   weekday: 3
                 },
                 actor: admin
               )
               |> Ash.create!()
    end
  end

  test "named guests marked present count toward the event's visitor headcount" do
    admin = admin_actor()
    org = create_organization!(admin)
    type = create_group_type!(admin, org.id, "Grupo pequeño")

    root = create_group!(admin, name: "Red Norte", organization_id: org.id)

    group =
      create_group!(admin,
        name: "Los Olivos",
        organization_id: org.id,
        parent_id: root.id,
        group_type_id: type.id
      )

    {_user, guest_profile} = actor_with_profile!("Invitada")
    {_user, absent_profile} = actor_with_profile!("Invitado ausente")

    for profile <- [guest_profile, absent_profile] do
      Membership
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, profile_id: profile.id, kind: :guest},
        actor: admin
      )
      |> Ash.create!()
    end

    event =
      create_recurring_event!(admin, group_id: group.id, reporting_group_type_id: type.id)
      |> generate!(admin)

    SgAdmin.Groups.Attendance
    |> Ash.Query.filter(profile_id == ^guest_profile.id)
    |> Ash.read_one!(actor: admin)
    |> Ash.Changeset.for_update(:set_status, %{status: :present}, actor: admin)
    |> Ash.update!()

    assert SgAdmin.Groups.EventAttendanceReport.by_member(event, admin).current_week_visitor_count ==
             1
  end
end
