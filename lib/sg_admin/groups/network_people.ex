defmodule SgAdmin.Groups.NetworkPeople do
  @moduledoc """
  The people directory behind the Personas screen (PLAN.md Etapa 7,
  `design_handoff_asistencia` §6) — every person in the leader's managed
  subtree with a six-week attendance pulse, so the screen is a real index
  and the profile is never reached without passing through a list.

  Read-only aggregation. "At risk" is the streak-based `AttendanceAlerts`
  set, not a `< 65%` cutoff — same reasoning as the alerts screen: the
  percentage is a trend, not a contact signal.
  """
  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.AttendanceAlerts
  alias SgAdmin.Groups.Queries.GroupSubtree

  @leader_roles SgAdmin.Groups.Roles.leader_roles()
  @weeks 6

  @doc """
  `opts`:
    * `:query`  — case-insensitive name substring
    * `:filter` — `"all"` (default) | `"at_risk"` | `"leaders"` |
      `"unassigned"` | `"consolidation"` (ETAPA_9.md §5b)
  """
  def list(scope_groups, actor, opts \\ [])

  def list([], _actor, _opts), do: []

  def list(scope_groups, actor, opts) do
    groups = GroupSubtree.groups(scope_groups)
    group_ids = Enum.map(groups, & &1.id)
    week_dates = week_dates()

    memberships =
      Groups.list_group_memberships!(
        actor: actor,
        query: [filter: [group_id: [in: group_ids], active: true]],
        load: [:group, profile: [:follow_up_owner, open_follow_up_case: [:stage]]]
      )

    by_profile = Enum.group_by(memberships, & &1.profile_id)
    leader_names = leader_names(memberships)
    strips = strips_by_profile(Map.keys(by_profile), group_ids, hd(week_dates), actor)
    at_risk = at_risk_ids(group_ids)

    by_profile
    |> Enum.map(fn {profile_id, mships} ->
      strip = Map.get(strips, profile_id, List.duplicate(:unmarked, @weeks))
      primary = primary_membership(mships)

      %{
        profile: hd(mships).profile,
        group_name: primary.group.name,
        mentor_name: leader_names[primary.group_id],
        leader?: Enum.any?(mships, &(&1.role in @leader_roles)),
        guest?: Enum.all?(mships, &(&1.kind == :guest)),
        at_risk?: MapSet.member?(at_risk, profile_id),
        strip: strip,
        percent: strip_percent(strip),
        last_seen: last_seen(strip, week_dates)
      }
    end)
    |> filter(opts)
    |> Enum.sort_by(& &1.profile.name)
  end

  @doc """
  The six-week attendance pulse for a single profile, scoped to the groups
  `actor` can see them in. `%{week_dates: [...], strip: [...], percent: n}`
  with `strip` a status per week, oldest first.
  """
  def pulse(profile_id, actor) do
    weeks = week_dates()

    group_ids =
      Groups.list_group_memberships!(
        actor: actor,
        query: [filter: [profile_id: profile_id, active: true]]
      )
      |> Enum.map(& &1.group_id)
      |> Enum.uniq()

    strip =
      case group_ids do
        [] ->
          List.duplicate(:unmarked, @weeks)

        _ ->
          Map.get(
            strips_by_profile([profile_id], group_ids, hd(weeks), actor),
            profile_id,
            List.duplicate(:unmarked, @weeks)
          )
      end

    %{
      week_dates: weeks,
      strip: strip,
      percent: strip_percent(strip),
      last_seen: last_seen(strip, weeks)
    }
  end

  # --- filtering ---------------------------------------------------------

  defp filter(people, opts) do
    people
    |> filter_query(opts[:query])
    |> filter_segment(opts[:filter])
  end

  defp filter_query(people, nil), do: people
  defp filter_query(people, ""), do: people

  defp filter_query(people, query) do
    q = String.downcase(String.trim(query))
    Enum.filter(people, &String.contains?(String.downcase(&1.profile.name), q))
  end

  defp filter_segment(people, f) when f in [nil, "", "all"], do: people
  defp filter_segment(people, "at_risk"), do: Enum.filter(people, & &1.at_risk?)
  defp filter_segment(people, "leaders"), do: Enum.filter(people, & &1.leader?)

  defp filter_segment(people, "unassigned"),
    do: Enum.filter(people, &is_nil(&1.profile.follow_up_owner_id))

  defp filter_segment(people, "consolidation"),
    do: Enum.filter(people, &(not is_nil(&1.profile.open_follow_up_case)))

  defp filter_segment(people, _), do: people

  # --- pieces ----------------------------------------------------------

  defp week_dates do
    monday = Date.beginning_of_week(SgAdmin.LocalDate.today())
    for i <- (@weeks - 1)..0//-1, do: Date.add(monday, -7 * i)
  end

  defp primary_membership(mships) do
    Enum.min_by(mships, &{(&1.role in @leader_roles && 1) || 0, &1.group.name})
  end

  defp leader_names(memberships) do
    memberships
    |> Enum.group_by(& &1.group_id)
    |> Map.new(fn {group_id, mships} -> {group_id, SgAdmin.Groups.Roles.leader_names(mships)} end)
  end

  defp at_risk_ids(group_ids) do
    %{alerts: alerts} = AttendanceAlerts.for_groups(group_ids)
    MapSet.new(alerts, & &1.profile.id)
  end

  # profile_id => [status per week, oldest first]
  defp strips_by_profile([], _group_ids, _cutoff, _actor), do: %{}

  defp strips_by_profile(profile_ids, group_ids, cutoff, actor) do
    weeks = week_dates()
    scope = MapSet.new(group_ids)

    Groups.list_meeting_attendances!(
      actor: actor,
      query: [filter: [profile_id: [in: profile_ids]]],
      load: [:meeting, source_meeting_attendance_group: []]
    )
    |> Enum.filter(fn a ->
      # `meeting.group_id` is nil for organization-scoped events (the shared
      # fan-out meeting) — those attendances carry the convening group on
      # the source `MeetingAttendanceGroup` instead.
      gid =
        a.meeting.group_id ||
          (a.source_meeting_attendance_group && a.source_meeting_attendance_group.group_id)

      MapSet.member?(scope, gid) and Date.compare(a.meeting.week_date, cutoff) != :lt
    end)
    |> Enum.group_by(& &1.profile_id)
    |> Map.new(fn {profile_id, atts} ->
      by_week = Enum.group_by(atts, &Date.beginning_of_week(&1.meeting.week_date))
      strip = Enum.map(weeks, &best_status(Map.get(by_week, &1, [])))
      {profile_id, strip}
    end)
  end

  @rank %{present: 3, justified: 2, absent: 1, unmarked: 0}
  defp best_status([]), do: :unmarked

  defp best_status(atts) do
    atts
    |> Enum.map(& &1.status)
    |> Enum.max_by(&Map.get(@rank, &1, 0))
  end

  defp strip_percent(strip) do
    marked = Enum.reject(strip, &(&1 == :unmarked))

    case marked do
      [] -> nil
      _ -> round(Enum.count(marked, &(&1 == :present)) / length(marked) * 100)
    end
  end

  defp last_seen(strip, week_dates) do
    strip
    |> Enum.zip(week_dates)
    |> Enum.filter(fn {status, _} -> status == :present end)
    |> List.last()
    |> case do
      {_, date} -> date
      nil -> nil
    end
  end
end
