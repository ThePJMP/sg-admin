defmodule SgAdmin.Groups.AttendanceReportTest do
  @moduledoc """
  Covers the group-by-week attendance percentage math behind the group
  dashboards (PLAN.md step 9): per-meeting percent, per-group average, and the
  no-meetings-yet edge case.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{AttendanceReport, Group, Membership, Meeting, Organization}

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

  defp create_member!(actor, group, name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(:create, %{profile_id: profile.id, group_id: group.id},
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

  defp mark_present!(actor, meeting, membership) do
    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(meeting_id == ^meeting.id and membership_id == ^membership.id)
      |> Ash.read!(actor: actor)

    attendance
    |> Ash.Changeset.for_update(:update, %{status: :present}, actor: actor)
    |> Ash.update!()
  end

  test "computes per-week percent and the group's average" do
    actor = admin_actor()
    group = create_group!(actor)
    ana = create_member!(actor, group, "Ana")
    beto = create_member!(actor, group, "Beto")

    week1 = create_meeting!(actor, group, ~D[2026-06-29])
    mark_present!(actor, week1, ana)

    week2 = create_meeting!(actor, group, ~D[2026-07-06])
    mark_present!(actor, week2, ana)
    mark_present!(actor, week2, beto)

    [%{group: reported_group, weeks: weeks, average_percent: average}] =
      AttendanceReport.by_group([group], actor)

    assert reported_group.id == group.id
    assert weeks == [%{week_date: ~D[2026-06-29], percent: 50.0}, %{week_date: ~D[2026-07-06], percent: 100.0}]
    assert average == 75.0
  end

  test "a group with no meetings yet reports empty weeks and no average" do
    actor = admin_actor()
    group = create_group!(actor)

    [%{weeks: weeks, average_percent: average}] = AttendanceReport.by_group([group], actor)

    assert weeks == []
    assert average == nil
  end

  test "limits the report to the most recent N weeks" do
    actor = admin_actor()
    group = create_group!(actor)
    ana = create_member!(actor, group, "Ana")

    old_meeting = create_meeting!(actor, group, ~D[2026-05-04])
    mark_present!(actor, old_meeting, ana)

    recent_meeting = create_meeting!(actor, group, ~D[2026-07-13])

    [%{weeks: weeks}] = AttendanceReport.by_group([group], actor, 1)

    assert weeks == [%{week_date: ~D[2026-07-13], percent: 0.0}]
    refute Enum.any?(weeks, &(&1.week_date == old_meeting.week_date))
    assert recent_meeting.week_date == ~D[2026-07-13]
  end
end
