defmodule SgAdmin.Groups.MemberAttendanceReportTest do
  @moduledoc """
  Covers the member-by-week attendance math behind the group dashboard: per-member
  percent, last-meeting status, low-attendance alerts, and the no-meetings-yet
  and no-members-yet edge cases.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, MemberAttendanceReport, Membership, Meeting, Organization}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp create_group!(actor, name \\ "Grupo A") do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
      |> Ash.create!()

    Group
    |> Ash.Changeset.for_create(:create, %{type: :small_group, name: name, organization_id: org.id, parent_id: nil},
      actor: actor
    )
    |> Ash.create!()
  end

  defp create_member!(actor, group, name, opts \\ []) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: profile.id, group_id: group.id}
      |> Map.merge(Map.new(opts)),
      actor: actor
    )
    |> Ash.create!()
  end

  defp create_meeting!(actor, group, week_date) do
    Meeting
    |> Ash.Changeset.for_create(:create, %{group_id: group.id, week_date: week_date},
      actor: actor
    )
    |> Ash.create!()
  end

  defp set_status!(actor, meeting, membership, status) do
    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(meeting_id == ^meeting.id and membership_id == ^membership.id)
      |> Ash.read!(actor: actor)

    attendance
    |> Ash.Changeset.for_update(:update, %{status: status}, actor: actor)
    |> Ash.update!()
  end

  test "computes per-member percent, last status, and the group average" do
    actor = admin_actor()
    group = create_group!(actor)
    ana = create_member!(actor, group, "Ana")
    beto = create_member!(actor, group, "Beto")

    week1 = create_meeting!(actor, group, ~D[2026-06-29])
    set_status!(actor, week1, ana, :present)
    set_status!(actor, week1, beto, :absent)

    week2 = create_meeting!(actor, group, ~D[2026-07-06])
    set_status!(actor, week2, ana, :present)
    set_status!(actor, week2, beto, :present)

    %{weeks: weeks, rows: rows, average_percent: average} =
      MemberAttendanceReport.by_member(group, actor)

    assert weeks == [~D[2026-06-29], ~D[2026-07-06]]

    ana_row = Enum.find(rows, &(&1.membership.id == ana.id))
    assert ana_row.percent == 100.0
    assert ana_row.present_count == 2
    assert ana_row.meeting_count == 2
    assert ana_row.last_status == :present

    beto_row = Enum.find(rows, &(&1.membership.id == beto.id))
    assert beto_row.percent == 50.0
    assert beto_row.last_status == :present

    assert average == 75.0
  end

  test "flags members below the low-attendance threshold as alerts" do
    actor = admin_actor()
    group = create_group!(actor)
    low = create_member!(actor, group, "Low")

    week1 = create_meeting!(actor, group, ~D[2026-06-29])
    set_status!(actor, week1, low, :absent)

    week2 = create_meeting!(actor, group, ~D[2026-07-06])
    set_status!(actor, week2, low, :absent)

    week3 = create_meeting!(actor, group, ~D[2026-07-13])
    set_status!(actor, week3, low, :present)

    %{alerts: alerts} = MemberAttendanceReport.by_member(group, actor)

    assert [%{reason: :low_attendance, percent: percent}] = alerts
    assert percent < 65.0
    assert Enum.find(alerts, &(&1.membership.id == low.id))
  end

  test "a group with no meetings yet reports empty weeks and no average" do
    actor = admin_actor()
    group = create_group!(actor)
    create_member!(actor, group, "Ana")

    %{weeks: weeks, average_percent: average, alerts: alerts} =
      MemberAttendanceReport.by_member(group, actor)

    assert weeks == []
    assert average == nil
    assert alerts == []
  end

  test "excludes inactive memberships from the report" do
    actor = admin_actor()
    group = create_group!(actor)
    create_member!(actor, group, "Inactivo", active: false)

    %{rows: rows} = MemberAttendanceReport.by_member(group, actor)

    assert rows == []
  end
end
