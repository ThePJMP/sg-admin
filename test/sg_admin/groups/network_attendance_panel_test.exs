defmodule SgAdmin.Groups.NetworkAttendancePanelTest do
  @moduledoc """
  Covers the network panel aggregator (PLAN.md Etapa 3): event scoping (only
  groups whose type reports the selected event show up), the default event
  (`defines_presence?`), and the period toggle not touching the weekly
  compliance window.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}

  alias SgAdmin.Groups.{
    Event,
    Group,
    GroupType,
    Meeting,
    Membership,
    NetworkAttendancePanel,
    Organization
  }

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

  defp event!(actor, group, reporting_type, title, opts \\ []) do
    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        group_id: group.id,
        title: title,
        is_recurring?: true,
        weekday: Keyword.get(opts, :weekday, 7),
        tracks_attendance?: true,
        reporting_group_type_id: reporting_type.id,
        defines_presence?: Keyword.get(opts, :defines_presence?, false)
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

  defp mark!(actor, meeting, membership, status) do
    SgAdmin.Groups.Attendance
    |> Ash.Query.filter(meeting_id == ^meeting.id and profile_id == ^membership.profile_id)
    |> Ash.read_one!(actor: actor)
    |> Ash.Changeset.for_update(:set_status, %{status: status}, actor: actor)
    |> Ash.update!()
  end

  test "the compliance table lists only groups whose type reports the selected event" do
    actor = admin_actor()
    org = org!(actor)
    cell_type = type!(actor, org, "Grupo")
    choir_type = type!(actor, org, "Coro")

    cell = group!(actor, org, "Grupo Los Olivos", cell_type)
    choir = group!(actor, org, "Coro Central", choir_type)

    service = event!(actor, cell, cell_type, "Culto dominical")
    _rehearsal = event!(actor, choir, choir_type, "Ensayo")

    cell_member = member!(actor, cell, "Ana")
    _choir_member = member!(actor, choir, "Beto")

    m = meeting!(actor, cell, service, ~D[2026-08-24])
    mark!(actor, m, cell_member, :present)

    panel = NetworkAttendancePanel.build([cell, choir], actor, event_id: service.id)

    assert panel.selected_event.id == service.id
    group_names = Enum.map(panel.compliance, & &1.group.name)
    assert "Grupo Los Olivos" in group_names
    refute "Coro Central" in group_names
  end

  test "defaults to the event that defines presence" do
    actor = admin_actor()
    org = org!(actor)
    cell_type = type!(actor, org, "Grupo")
    cell = group!(actor, org, "Grupo", cell_type)
    _member = member!(actor, cell, "Ana")

    _reunion = event!(actor, cell, cell_type, "Reunión de grupo", weekday: 3)

    service =
      event!(actor, cell, cell_type, "Culto dominical", defines_presence?: true, weekday: 7)

    panel = NetworkAttendancePanel.build([cell], actor, [])

    assert panel.selected_event.id == service.id
  end

  test "changing the period leaves the compliance week untouched" do
    actor = admin_actor()
    org = org!(actor)
    cell_type = type!(actor, org, "Grupo")
    cell = group!(actor, org, "Grupo", cell_type)
    _member = member!(actor, cell, "Ana")
    service = event!(actor, cell, cell_type, "Culto", defines_presence?: true)
    _m = meeting!(actor, cell, service, ~D[2026-08-24])

    week = ~D[2026-08-24]

    six = NetworkAttendancePanel.build([cell], actor, period: "6w", compliance_week: week)
    year = NetworkAttendancePanel.build([cell], actor, period: "12m", compliance_week: week)

    assert six.period == "6w"
    assert year.period == "12m"
    assert six.compliance_week == year.compliance_week
  end

  test "a group that marked its meeting as skipped counts as reported, not delinquent" do
    actor = admin_actor()
    org = org!(actor)
    cell_type = type!(actor, org, "Grupo")
    cell = group!(actor, org, "Grupo Los Olivos", cell_type)
    _member = member!(actor, cell, "Ana")
    service = event!(actor, cell, cell_type, "Culto dominical", defines_presence?: true)

    week = ~D[2026-08-24]
    m = meeting!(actor, cell, service, week)

    mag =
      SgAdmin.Groups.MeetingAttendanceGroup
      |> Ash.Query.filter(meeting_id == ^m.id and group_id == ^cell.id)
      |> Ash.read_one!(actor: actor)

    mag
    |> Ash.Changeset.for_update(:skip, %{}, actor: actor)
    |> Ash.update!()

    panel =
      NetworkAttendancePanel.build([cell], actor, event_id: service.id, compliance_week: week)

    {reported, total} = panel.kpis.groups_reported
    assert reported == 1
    assert total == 1

    [row] = panel.compliance
    assert row.skipped?
    assert row.unmarked == 0
    assert row.reported?
  end

  test "coverage counts marked vs listed people so a partial capture isn't read as complete" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Grupo")
    cell = group!(actor, org, "Grupo Los Olivos", type)
    service = event!(actor, cell, type, "Culto dominical", defines_presence?: true)
    ana = member!(actor, cell, "Ana")
    _beto = member!(actor, cell, "Beto")

    week = ~D[2026-08-24]
    m = meeting!(actor, cell, service, week)
    mark!(actor, m, ana, :present)

    panel =
      NetworkAttendancePanel.build([cell], actor, event_id: service.id, compliance_week: week)

    assert panel.kpis.coverage == {1, 2}
    assert panel.kpis.incomplete_groups == 1

    assert SgAdminWeb.HomeMetricsComponents.coverage_line(panel.kpis) ==
             "Marcadas 1 de 2 · 1 grupo incompleto"
  end
end
