defmodule SgAdmin.Groups.AttendanceReportTest do
  @moduledoc """
  Covers the activity-by-week attendance percentage math behind the zone/network
  dashboards (PLAN.md step 9): per-meeting percent, per-activity average, and the
  no-meetings-yet edge case.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Activity, AttendanceReport, Membership, Meeting, Network, Organization, Zone}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp create_activity!(actor, name \\ "Grupo A") do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
      |> Ash.create!()

    network =
      Network
      |> Ash.Changeset.for_create(:create, %{name: "Red Norte", organization_id: org.id},
        actor: actor
      )
      |> Ash.create!()

    zone =
      Zone
      |> Ash.Changeset.for_create(:create, %{name: "Zona 1", network_id: network.id},
        actor: actor
      )
      |> Ash.create!()

    Activity
    |> Ash.Changeset.for_create(:create, %{name: name, zone_id: zone.id}, actor: actor)
    |> Ash.create!()
  end

  defp create_member!(actor, activity, name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(:create, %{profile_id: profile.id, activity_id: activity.id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp create_meeting!(actor, activity, week_date) do
    Meeting
    |> Ash.Changeset.for_create(:create, %{activity_id: activity.id, week_date: week_date},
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

  test "computes per-week percent and the activity's average" do
    actor = admin_actor()
    activity = create_activity!(actor)
    ana = create_member!(actor, activity, "Ana")
    beto = create_member!(actor, activity, "Beto")

    week1 = create_meeting!(actor, activity, ~D[2026-06-29])
    mark_present!(actor, week1, ana)

    week2 = create_meeting!(actor, activity, ~D[2026-07-06])
    mark_present!(actor, week2, ana)
    mark_present!(actor, week2, beto)

    [%{activity: reported_activity, weeks: weeks, average_percent: average}] =
      AttendanceReport.by_group([activity], actor)

    assert reported_activity.id == activity.id
    assert weeks == [%{week_date: ~D[2026-06-29], percent: 50.0}, %{week_date: ~D[2026-07-06], percent: 100.0}]
    assert average == 75.0
  end

  test "an activity with no meetings yet reports empty weeks and no average" do
    actor = admin_actor()
    activity = create_activity!(actor)

    [%{weeks: weeks, average_percent: average}] = AttendanceReport.by_group([activity], actor)

    assert weeks == []
    assert average == nil
  end

  test "limits the report to the most recent N weeks" do
    actor = admin_actor()
    activity = create_activity!(actor)
    ana = create_member!(actor, activity, "Ana")

    old_meeting = create_meeting!(actor, activity, ~D[2026-05-04])
    mark_present!(actor, old_meeting, ana)

    recent_meeting = create_meeting!(actor, activity, ~D[2026-07-13])

    [%{weeks: weeks}] = AttendanceReport.by_group([activity], actor, 1)

    assert weeks == [%{week_date: ~D[2026-07-13], percent: 0.0}]
    refute Enum.any?(weeks, &(&1.week_date == old_meeting.week_date))
    assert recent_meeting.week_date == ~D[2026-07-13]
  end
end
