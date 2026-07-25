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
      weekday: Keyword.get(opts, :weekday, Date.utc_today() |> Date.day_of_week())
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
      culto = create_group!(admin, name: "Culto", organization_id: org.id)
      {coordinator_user, coordinator_profile} = actor_with_profile!("Coordinador")
      add_membership!(admin, culto.id, coordinator_profile.id, :coordinator)

      assert {:ok, event} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: culto.id,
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
      assert event.group_id == culto.id
      assert event.tracks_attendance? == false
    end

    test "description and time are optional" do
      admin = admin_actor()
      org = create_organization!(admin)
      culto = create_group!(admin, name: "Culto", organization_id: org.id)

      assert {:ok, event} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{group_id: culto.id, is_recurring?: false, title: "Ayuno", date: ~D[2026-09-01]},
                 actor: admin
               )
               |> Ash.create()

      assert is_nil(event.description)
      assert is_nil(event.time)
    end

    test "a one-off event must declare a date" do
      admin = admin_actor()
      org = create_organization!(admin)
      culto = create_group!(admin, name: "Culto", organization_id: org.id)

      assert {:error, %Ash.Error.Invalid{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{group_id: culto.id, is_recurring?: false, title: "Ayuno"},
                 actor: admin
               )
               |> Ash.create()
    end

    test "a one-off event cannot declare a weekday" do
      admin = admin_actor()
      org = create_organization!(admin)
      culto = create_group!(admin, name: "Culto", organization_id: org.id)

      assert {:error, %Ash.Error.Invalid{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: culto.id,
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
      culto = create_group!(admin, name: "Culto", organization_id: org.id)
      {coordinator_user, coordinator_profile} = actor_with_profile!("Coordinador")
      add_membership!(admin, culto.id, coordinator_profile.id, :coordinator)

      event =
        Event
        |> Ash.Changeset.for_create(
          :create,
          %{group_id: culto.id, is_recurring?: false, title: "Ayuno", date: ~D[2026-09-01]},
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
      culto = create_group!(admin, name: "Culto", organization_id: org.id)
      {leader_user, leader_profile} = actor_with_profile!("Encargado")
      add_membership!(admin, culto.id, leader_profile.id, :leader)

      assert {:error, %Ash.Error.Forbidden{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{group_id: culto.id, is_recurring?: false, title: "Ayuno", date: ~D[2026-09-01]},
                 actor: leader_user
               )
               |> Ash.create()
    end

    test "a coordinator who does not manage the organizing group cannot create an event for it" do
      admin = admin_actor()
      org = create_organization!(admin)
      culto = create_group!(admin, name: "Culto", organization_id: org.id)
      other_group = create_group!(admin, name: "Otro Grupo", organization_id: org.id)
      {coordinator_user, coordinator_profile} = actor_with_profile!("Coordinador Ajeno")
      add_membership!(admin, other_group.id, coordinator_profile.id, :coordinator)

      assert {:error, %Ash.Error.Forbidden{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{group_id: culto.id, is_recurring?: false, title: "Ayuno", date: ~D[2026-09-01]},
                 actor: coordinator_user
               )
               |> Ash.create()
    end

    test "a coordinator of an ancestor group can create an event for a descendant" do
      admin = admin_actor()
      org = create_organization!(admin)
      red = create_group!(admin, name: "Red", organization_id: org.id)
      culto = create_group!(admin, name: "Culto", organization_id: org.id, parent_id: red.id)
      {coordinator_user, coordinator_profile} = actor_with_profile!("Coordinador Red")
      add_membership!(admin, red.id, coordinator_profile.id, :coordinator)

      assert {:ok, _} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{group_id: culto.id, is_recurring?: false, title: "Ayuno", date: ~D[2026-09-01]},
                 actor: coordinator_user
               )
               |> Ash.create()
    end

    test "anyone can read events" do
      admin = admin_actor()
      org = create_organization!(admin)
      culto = create_group!(admin, name: "Culto", organization_id: org.id)

      Event
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: culto.id, is_recurring?: false, title: "Ayuno", date: ~D[2026-09-01]},
        actor: admin
      )
      |> Ash.create!()

      {_unrelated_user, _unrelated_profile} = actor_with_profile!("Sin Relación")

      assert [%Event{}] = Ash.read!(Event, authorize?: false)
    end

    test "tracking attendance on a one-off event without a reporting source is rejected" do
      admin = admin_actor()
      org = create_organization!(admin)
      culto = create_group!(admin, name: "Culto", organization_id: org.id)

      assert {:error, %Ash.Error.Invalid{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: culto.id,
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
      mentoria_type = create_group_type!(admin, org.id, "Mentoria")
      culto = create_group!(admin, name: "Culto", organization_id: org.id)

      event =
        Event
        |> Ash.Changeset.for_create(
          :create,
          %{
            group_id: culto.id,
            is_recurring?: false,
            title: "Retiro",
            date: ~D[2026-08-17],
            tracks_attendance?: true,
            reporting_group_type_id: mentoria_type.id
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

      event =
        create_recurring_event!(admin, group_id: culto.id, reporting_group_type_id: mentoria_type.id)

      generated = generate!(event, admin)
      assert generated.id == event.id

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

      event =
        create_recurring_event!(admin, group_id: culto.id, reporting_group_type_id: mentoria_type.id)

      generate!(event, admin)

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

      event =
        create_recurring_event!(admin, group_id: culto.id, reporting_group_type_id: mentoria_type.id)

      generate!(event, admin)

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

      event =
        create_recurring_event!(admin, group_id: culto.id, reporting_group_type_id: mentoria_type.id)

      generate!(event, admin)
      generate!(event, admin)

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

      event =
        create_recurring_event!(admin, group_id: culto.id, reporting_group_type_id: mentoria_type.id)

      generate!(event, admin)

      [meeting] = Meeting |> Ash.Query.filter(group_id == ^culto.id) |> Ash.read!(actor: admin)
      assert attendance_group_ids(meeting, admin) == [culto.id]

      new_mentoria =
        create_group!(admin,
          name: "Mentoria Nueva",
          organization_id: org.id,
          parent_id: culto.id,
          group_type_id: mentoria_type.id
        )

      generate!(event, admin)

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

      event =
        create_recurring_event!(admin, group_id: culto.id, reporting_group_type_id: mentoria_type.id)

      generate!(event, admin)

      [meeting] = Meeting |> Ash.Query.filter(group_id == ^culto.id) |> Ash.read!(actor: admin)
      attendances = Ash.load!(meeting, [:attendances], actor: admin).attendances

      assert Enum.any?(attendances, &(&1.profile_id == membership.profile_id))
    end

    test "a recurring event cannot be created twice for the same group and weekday" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoria_type = create_group_type!(admin, org.id, "Mentoria")
      culto = create_group!(admin, name: "Culto", organization_id: org.id)

      create_recurring_event!(admin,
        group_id: culto.id,
        reporting_group_type_id: mentoria_type.id,
        weekday: 7
      )

      assert {:error, %Ash.Error.Invalid{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: culto.id,
                   is_recurring?: true,
                   tracks_attendance?: true,
                   reporting_group_type_id: mentoria_type.id,
                   weekday: 7
                 },
                 actor: admin
               )
               |> Ash.create()
    end

    test "a coordinator of the organizing group can create a recurring event for it" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoria_type = create_group_type!(admin, org.id, "Mentoria")
      culto = create_group!(admin, name: "Culto", organization_id: org.id)

      {coordinator_user, coordinator_profile} = actor_with_profile!("Coordinador Culto")
      add_membership!(admin, culto.id, coordinator_profile.id, :coordinator)

      assert {:ok, _} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: culto.id,
                   is_recurring?: true,
                   tracks_attendance?: true,
                   reporting_group_type_id: mentoria_type.id,
                   weekday: 7
                 },
                 actor: coordinator_user
               )
               |> Ash.create()
    end

    test "a leader of the organizing group cannot create a recurring event for it" do
      admin = admin_actor()
      org = create_organization!(admin)
      mentoria_type = create_group_type!(admin, org.id, "Mentoria")
      culto = create_group!(admin, name: "Culto", organization_id: org.id)

      {leader_user, leader_profile} = actor_with_profile!("Encargado Culto")
      add_membership!(admin, culto.id, leader_profile.id, :leader)

      assert {:error, %Ash.Error.Forbidden{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: culto.id,
                   is_recurring?: true,
                   tracks_attendance?: true,
                   reporting_group_type_id: mentoria_type.id,
                   weekday: 7
                 },
                 actor: leader_user
               )
               |> Ash.create()
    end

    test "generation attaches a reporting title's holders at the event's scope" do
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

      event =
        create_recurring_event!(admin,
          group_id: culto.id,
          reporting_title_id: title.id,
          reporting_title_scope_group_id: red.id
        )

      generate!(event, admin)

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

      event =
        create_recurring_event!(admin,
          group_id: culto.id,
          reporting_title_id: title.id,
          reporting_title_scope_group_id: red.id
        )

      generate!(event, admin)
      generate!(event, admin)

      [meeting] = Meeting |> Ash.Query.filter(group_id == ^culto.id) |> Ash.read!(actor: admin)

      attached =
        MeetingAttendanceTitle
        |> Ash.Query.filter(meeting_id == ^meeting.id and title_id == ^title.id)
        |> Ash.read!(actor: admin)

      assert length(attached) == 1
    end

    test "a tracked recurring event must declare a reporting group type or a reporting title" do
      admin = admin_actor()
      org = create_organization!(admin)
      culto = create_group!(admin, name: "Culto", organization_id: org.id)

      assert {:error, %Ash.Error.Invalid{}} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{
                   group_id: culto.id,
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
      culto = create_group!(admin, name: "Culto", organization_id: org.id)

      assert {:ok, event} =
               Event
               |> Ash.Changeset.for_create(
                 :create,
                 %{group_id: culto.id, is_recurring?: true, weekday: 7},
                 actor: admin
               )
               |> Ash.create()

      assert event.tracks_attendance? == false
    end

    test "characterization: two tracked recurring events on the same group land in the same Meeting when their generated weeks coincide" do
      # Today Meeting's identity is [group_id, week_date] only, with no
      # event_id awareness in that identity. "Culto" (weekday 7) and
      # "Oración" (weekday 3) both belong to the same organizing group and
      # both fall within the same calendar week, so get_or_create_current
      # resolves them to the *same* underlying Meeting row — the second
      # generate_meeting call just attaches its own reporting source to the
      # first event's Meeting instead of creating an independent one. This
      # is the bug the event-scoped attendance work fixes.
      admin = admin_actor()
      org = create_organization!(admin)
      mentoria_type = create_group_type!(admin, org.id, "Mentoria")
      culto = create_group!(admin, name: "Culto", organization_id: org.id)

      culto_event =
        create_recurring_event!(admin,
          group_id: culto.id,
          reporting_group_type_id: mentoria_type.id,
          weekday: 7
        )

      oracion_event =
        create_recurring_event!(admin,
          group_id: culto.id,
          reporting_group_type_id: mentoria_type.id,
          weekday: 3
        )

      generate!(culto_event, admin)
      generate!(oracion_event, admin)

      meetings = Meeting |> Ash.Query.filter(group_id == ^culto.id) |> Ash.read!(actor: admin)

      assert length(meetings) == 1

      [meeting] = meetings
      assert meeting.event_id == culto_event.id
    end
  end
end
