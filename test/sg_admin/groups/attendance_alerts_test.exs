defmodule SgAdmin.Groups.AttendanceAlertsTest do
  @moduledoc """
  Covers the person-attendance alert engine (PLAN.md Etapa 5): per-event
  streaks against a base line, the `:disconnecting` / `:dropped_event`
  classification, each `AbsenceReason.breaks_streak?` (PLAN.md Etapa 8), the
  `:no_data` list for rows the leader never marked, and the `:followups`
  list for people away a while with a reason already on record.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.AttendanceAlerts
  alias SgAdmin.Groups.{Event, Group, GroupType, Meeting, Membership, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp org!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
    |> Ash.create!()
  end

  defp type!(actor, org, name) do
    GroupType
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, organization_id: org.id, allow_root?: true},
      actor: actor
    )
    |> Ash.create!()
  end

  defp group!(actor, org, name, type) do
    Group
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, organization_id: org.id, group_type_id: type.id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp event!(actor, group, type, title, weekday \\ 7) do
    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        group_id: group.id,
        title: title,
        is_recurring?: true,
        tracks_attendance?: true,
        reporting_group_type_id: type.id,
        weekday: weekday
      },
      actor: actor
    )
    |> Ash.create!()
  end

  defp member!(actor, group, name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(:create, %{profile_id: profile.id, group_id: group.id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp meeting!(actor, group, event, week_date) do
    Meeting
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, event_id: event.id, week_date: week_date},
      actor: actor
    )
    |> Ash.create!()
  end

  @reason_names %{
    illness: "Enfermedad",
    travel: "Viaje",
    work_or_study: "Trabajo o estudio",
    family: "Familia",
    other: "Otro"
  }

  defp mark!(actor, meeting, membership, status, reason \\ nil) do
    attrs =
      if reason,
        do: %{status: status, absence_reason_id: reason_id!(meeting, reason)},
        else: %{status: status}

    SgAdmin.Groups.Attendance
    |> Ash.Query.filter(meeting_id == ^meeting.id and profile_id == ^membership.profile_id)
    |> Ash.read_one!(actor: actor)
    |> Ash.Changeset.for_update(:set_status, attrs, actor: actor)
    |> Ash.update!()
  end

  defp reason_id!(meeting, atom) do
    meeting = Ash.load!(meeting, [group: [:organization]], authorize?: false)
    org_id = meeting.organization_id || meeting.group.organization_id
    name = Map.fetch!(@reason_names, atom)

    SgAdmin.Groups.list_absence_reasons!(authorize?: false)
    |> Enum.find(&(&1.organization_id == org_id and &1.name == name))
    |> Map.fetch!(:id)
  end

  # Four consecutive Sundays ending last week.
  defp weeks do
    base = Date.beginning_of_week(Date.add(SgAdmin.LocalDate.today(), -7))
    for i <- 3..0//-1, do: Date.add(base, -7 * i)
  end

  # Creates one meeting per week for `event` and marks `membership` with the
  # given status list (oldest first). `nil` leaves the row unmarked.
  defp history!(actor, group, event, membership, statuses) do
    weeks()
    |> Enum.zip(statuses)
    |> Enum.each(fn {week, status} ->
      m = meeting!(actor, group, event, week)

      case status do
        nil -> :ok
        {s, reason} -> mark!(actor, m, membership, s, reason)
        s -> mark!(actor, m, membership, s)
      end
    end)
  end

  defp run(group, opts \\ []) do
    AttendanceAlerts.for_groups([group.id], opts)
  end

  alias SgAdmin.Groups.AttendanceAlertSettings

  test "watch_newcomers?: a recent member with two absences lands in :newcomers" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    nuevo = member!(actor, group, "Nuevo")

    history!(actor, group, service, nuevo, [:present, :absent, :absent, :present])

    off = run(group)
    assert off.newcomers == []

    on = run(group, settings: %AttendanceAlertSettings{watch_newcomers?: true})
    assert [%{profile: %{name: "Nuevo"}, absences: 2}] = on.newcomers
    assert on.alerts == []
  end

  test "watch_newcomers?: someone who joined months ago is not a newcomer" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")

    veteran = member!(actor, group, "Veterana")

    veteran
    |> Ash.Changeset.for_update(:update, %{}, authorize?: false)
    |> Ash.Changeset.force_change_attribute(
      :inserted_at,
      DateTime.add(DateTime.utc_now(), -120 * 24 * 3600, :second)
    )
    |> Ash.update!()

    history!(actor, group, service, veteran, [:present, :absent, :absent, :present])

    assert run(group, settings: %AttendanceAlertSettings{watch_newcomers?: true}).newcomers == []
  end

  test "watch_newcomers?: joined_at is the local day, not the UTC day, for an evening join" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    nuevo = member!(actor, group, "Nuevo")

    # 21:00 local today (UTC-5) is already tomorrow in UTC.
    evening_utc =
      SgAdmin.LocalDate.today() |> Date.add(1) |> DateTime.new!(~T[02:00:00], "Etc/UTC")

    nuevo
    |> Ash.Changeset.for_update(:update, %{}, authorize?: false)
    |> Ash.Changeset.force_change_attribute(:inserted_at, evening_utc)
    |> Ash.update!()

    history!(actor, group, service, nuevo, [:present, :absent, :absent, :present])

    on = run(group, settings: %AttendanceAlertSettings{watch_newcomers?: true})
    assert [%{joined_at: joined_at}] = on.newcomers
    assert joined_at == SgAdmin.LocalDate.today()
  end

  test "notify_network_leader_on_silence?: a group with a tracked event and no marks is silent" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    _service = event!(actor, group, type, "Culto")
    _member = member!(actor, group, "Ana")

    off = run(group, settings: %AttendanceAlertSettings{notify_network_leader_on_silence?: false})
    assert off.silent_groups == []

    silent =
      run(group, settings: %AttendanceAlertSettings{notify_network_leader_on_silence?: true})

    assert [%{group: %{name: "Los Olivos"}}] = silent.silent_groups
  end

  test "a group that recorded attendance recently is not silent" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    ana = member!(actor, group, "Ana")

    history!(actor, group, service, ana, [nil, nil, nil, :present])

    assert run(group, settings: %AttendanceAlertSettings{notify_network_leader_on_silence?: true}).silent_groups ==
             []
  end

  describe "silence with an organization-wide event" do
    setup do
      actor = admin_actor()
      org = org!(actor)
      type = type!(actor, org, "Grupo pequeño")
      olivos = group!(actor, org, "Los Olivos", type)
      cedros = group!(actor, org, "Los Cedros", type)
      ana = member!(actor, olivos, "Ana")
      _beto = member!(actor, cedros, "Beto")

      event =
        SgAdmin.GroupFixtures.create_tracked_event!(actor, %{organization_id: org.id},
          reporting_group_type_id: type.id
        )

      SgAdmin.GroupFixtures.generate_meeting!(event, actor)

      meeting =
        Meeting
        |> Ash.Query.filter(event_id == ^event.id)
        |> Ash.read_one!(authorize?: false)

      %{actor: actor, olivos: olivos, cedros: cedros, ana: ana, meeting: meeting}
    end

    test "a group that marked the org event is not silent; one that didn't is, by name", ctx do
      mark!(ctx.actor, ctx.meeting, ctx.ana, :present)

      silent =
        AttendanceAlerts.for_groups([ctx.olivos.id, ctx.cedros.id],
          settings: %AttendanceAlertSettings{notify_network_leader_on_silence?: true}
        ).silent_groups

      assert [%{group: %{name: "Los Cedros"}}] = silent
    end

    test "both are silent while nobody marks", ctx do
      silent =
        AttendanceAlerts.for_groups([ctx.olivos.id, ctx.cedros.id],
          settings: %AttendanceAlertSettings{notify_network_leader_on_silence?: true}
        ).silent_groups

      assert ["Los Cedros", "Los Olivos"] == Enum.map(silent, & &1.group.name)
    end
  end

  test ":dropped_event when one applicable event is fallen but another is still active" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    house = event!(actor, group, type, "Reunión de casa", 3)
    ana = member!(actor, group, "Ana")

    history!(actor, group, service, ana, [:present, :absent, :absent, :absent])
    history!(actor, group, house, ana, [:present, :present, :present, :present])

    %{alerts: [alert]} = run(group)

    assert alert.level == :dropped_event
    assert [%{event: %{title: "Culto"}, weeks: 3}] = alert.events
    assert alert.action =~ "horario"
  end

  test ":disconnecting when every applicable event with a base line is fallen" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    house = event!(actor, group, type, "Reunión de casa", 3)
    ana = member!(actor, group, "Ana")

    history!(actor, group, service, ana, [:present, :absent, :absent, :absent])
    history!(actor, group, house, ana, [:present, :absent, :absent, :absent])

    %{alerts: [alert]} = run(group)

    assert alert.level == :disconnecting
    assert alert.action =~ "Llamar"
    assert MapSet.new(alert.events, & &1.event.title) == MapSet.new(["Culto", "Reunión de casa"])
  end

  test "a row the leader never marked lands in :no_data, not as an absence" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    ana = member!(actor, group, "Ana")

    history!(actor, group, service, ana, [:present, nil, nil, nil])

    %{alerts: alerts, no_data: no_data} = run(group)

    assert alerts == []
    assert [%{profile: %{name: "Ana"}, events: [%{title: "Culto"}]}] = no_data
  end

  test "each alert carries last_absence_on, the newest missed week" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    ana = member!(actor, group, "Ana")

    history!(actor, group, service, ana, [:present, :absent, :absent, :absent])

    assert [%{last_absence_on: last}] = run(group).alerts
    assert last == List.last(weeks())
  end

  test "the pre-generated current-week meeting only counts as «sin datos» from Wednesday" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    ana = member!(actor, group, "Ana")

    history!(actor, group, service, ana, [:present, :present, :present, :present])
    monday = Date.beginning_of_week(SgAdmin.LocalDate.today())
    meeting!(actor, group, service, monday)

    assert run(group, anchor: Date.add(monday, 1)).no_data == []
    assert [%{profile: %{name: "Ana"}}] = run(group, anchor: Date.add(monday, 2)).no_data
  end

  test "a reason with breaks_streak?: false makes a run of justified absences fire" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    ana = member!(actor, group, "Ana")

    # "Trabajo o estudio" is switched to count toward the streak like a plain
    # absence, even though the status stays :justified.
    work =
      SgAdmin.Groups.list_absence_reasons!(authorize?: false)
      |> Enum.find(&(&1.organization_id == org.id and &1.name == "Trabajo o estudio"))

    SgAdmin.Groups.update_absence_reason!(work, %{breaks_streak?: false}, actor: actor)

    history!(actor, group, service, ana, [
      :present,
      {:justified, :work_or_study},
      {:justified, :work_or_study},
      {:justified, :work_or_study}
    ])

    assert %{alerts: [%{level: :disconnecting}]} = run(group)
  end

  test "a run of justified absences with a break-the-streak reason does not fire" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    ana = member!(actor, group, "Ana")

    # "Enfermedad" keeps its seeded default (breaks_streak?: true).
    history!(actor, group, service, ana, [
      :present,
      {:justified, :illness},
      {:justified, :illness},
      {:justified, :illness}
    ])

    assert %{alerts: []} = run(group)
  end

  test "an event the person never attended in the window generates no alert" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    house = event!(actor, group, type, "Reunión de casa", 3)
    ana = member!(actor, group, "Ana")

    # Never present at Culto → no base line there.
    history!(actor, group, service, ana, [:absent, :absent, :absent, :absent])
    history!(actor, group, house, ana, [:present, :absent, :absent, :absent])

    %{alerts: [alert]} = run(group)

    assert alert.level == :disconnecting
    assert [%{event: %{title: "Reunión de casa"}}] = alert.events
  end

  test "a long run of justified absences with a recorded reason lands in :followups, not :alerts" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    ana = member!(actor, group, "Ana")

    history!(actor, group, service, ana, [
      :present,
      :present,
      {:justified, :illness},
      {:justified, :illness}
    ])

    %{alerts: alerts, followups: followups} = run(group)

    assert alerts == []

    assert [
             %{
               profile: %{name: "Ana"},
               events: [%{event: %{title: "Culto"}, weeks: 2, reason: "Enfermedad"}]
             }
           ] =
             followups
  end

  test "a run of absences with no recorded reason is not a followup" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    ana = member!(actor, group, "Ana")

    history!(actor, group, service, ana, [:present, :present, :justified, :justified])

    assert %{alerts: [], followups: []} = run(group)
  end

  test "a profile with an alert level is never also listed as a followup" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    ana = member!(actor, group, "Ana")

    history!(actor, group, service, ana, [
      :present,
      {:absent, :illness},
      {:absent, :illness},
      {:absent, :illness}
    ])

    %{alerts: [%{level: :disconnecting}], followups: followups} = run(group)
    assert followups == []
  end

  test "settings come from the organization when not passed explicitly" do
    actor = admin_actor()
    org = org!(actor)

    org
    |> Ash.Changeset.for_update(
      :update_attendance_alert_settings,
      %{attendance_alert_settings: %{consecutive_absences_threshold: 2}},
      actor: actor
    )
    |> Ash.update!()

    type = type!(actor, org, "Grupo pequeño")
    group = group!(actor, org, "Los Olivos", type)
    service = event!(actor, group, type, "Culto")
    ana = member!(actor, group, "Ana")

    # Two absences — below the default 3, at the org's configured 2.
    history!(actor, group, service, ana, [:present, :present, :absent, :absent])

    %{alerts: [%{level: :disconnecting}], settings: settings} = run(group)
    assert settings.consecutive_absences_threshold == 2
  end
end
