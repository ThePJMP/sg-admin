defmodule SgAdmin.Groups.EventAttendanceReport do
  @moduledoc """
  Builds the member-by-week attendance table for one `Event` — the
  event-scoped equivalent of `MemberAttendanceReport.by_member/3`. Filters
  `Meeting`s by `event_id` instead of `group_id`, so a group with several
  tracked events (e.g. "Culto" and "Reunión de oración") gets one
  independent report per event instead of a single report mixing both.
  Not an Ash resource — a read-only aggregation over `Meeting`/`Attendance`
  for one event.
  """

  alias SgAdmin.Groups
  alias SgAdmin.Groups.AttendanceThresholds
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup
  alias SgAdmin.Groups.EventScope

  @default_weeks 6
  @cross_event_streak_alert 3

  @doc """
  For the given event's contributing group(s) active memberships — one
  organizing group for a group-scoped event, or the union of every attached
  `MeetingAttendanceGroup` roster for an organization-scoped event (see
  `SgAdmin.Groups.EventScope.attendee_group_ids/2`) — returns each
  member's last `:weeks` attendance statuses (oldest to newest) across this
  event's `Meeting`s, plus their overall percentage.

  Accepts an `opts` keyword list:

    * `:weeks` — how many meetings to include, defaults to #{@default_weeks}.
    * `:anchor` — the most recent `week_date` to include, defaults to
      `Date.utc_today/0`. Lets a caller look at a window ending on some past
      week (e.g. "the 4 weeks up to and including March 5") instead of
      always the most recent meetings as of today.
    * `:managed_group_ids` — a caller-precomputed
      `ActorManagesMembershipGroup.managed_group_ids/2` result for `actor`,
      attached to the `Membership` read below so it skips recomputing the
      group-tree walk. Optional — omitted, that read just computes it itself.

      %{
        weeks: [%{date: ~D[...], coverage_percent: 90.0}, ...],
        rows: [
          %{
            membership: %Membership{group: %Group{}},
            statuses: [:present, :absent, ...],
            absence_reasons: [:illness, nil, ...],
            present_count: 5,
            meeting_count: 6,
            percent: 83.3,
            last_status: :present,
            absence_streak: 0,
            cross_event_streak: 1
          },
          ...
        ],
        average_percent: 78.2,
        period_delta: 5.2,
        alerts: [
          %{membership: %Membership{}, reason: :low_attendance, percent: 48.0},
          %{membership: %Membership{}, reason: :cross_event_absence, streak: 3},
          ...
        ],
        absence_reasons: %{illness: 3, travel: 1, ...},
        group_tree: [...],
        current_week_visitor_count: 4
      }

  `weeks` is now a list of maps with `:date` and `:coverage_percent` (% of
  attendance rows that were marked in that meeting — not `:unmarked`),
  scoped to the actor's own visible memberships (see `rows` below) rather
  than every `Attendance` row on the `Meeting` — an organization-scoped
  event's `Meeting` is shared across every contributing group, so a plain
  group leader's coverage figure reflects only their own group's roster,
  not the whole event.

  `absence_streak` counts consecutive trailing `:absent`/`:justified`
  statuses in *this event's* meetings. `cross_event_streak` counts
  consecutive recent calendar weeks in which the member was absent from at
  least one meeting across *all* events they belong to — so a member who
  misses "Culto" and "Reunión de oración" in the same week appears with a
  higher cross-event streak even if each event dashboard shows only partial
  data.

  `period_delta` is the average change in attendance rate between the first
  half and second half of the reporting window, in percentage points.

  `absence_reasons` aggregates all non-nil `absence_reason` values across
  every member row.

  Members with no meetings yet get `statuses: []` and `percent: nil`, and are
  excluded from `average_percent`, `period_delta`, and low-attendance alerts.

  A profile belonging to more than one contributing group (e.g. a mentor
  who's both a direct disciple of one mentoría and the leader of their own
  nested one) gets one `rows` entry per `Membership` — same attendance
  status in each, since `Attendance` is keyed by profile per meeting — but
  only counts once toward `average_percent`/`alerts`, so a doubly-counted
  member doesn't skew the event-wide numbers.

  `group_tree` nests `rows` by each contributing group's `parent_id` (scoped
  to `event`'s own attendee groups — see `EventScope.attendee_group_ids/2` —
  so unrelated ancestors/descendants outside the event don't show up). Each
  node's `rows` holds only that group's *direct* members, not its
  descendants', so callers can render one section per group instead of one
  flat table. Each node also carries `visitor_count` — that group's guest
  headcount for the most recent meeting in the window (0 if the group wasn't
  attached to that meeting).

  `current_week_visitor_count` is the same headcount summed across every
  contributing group the actor can see (same visibility scope as `rows`),
  for the most recent meeting in the window. It adds the anonymous counter
  to the named guests (`Membership.kind: :guest`) marked present that week.
  The anonymous part isn't tied to a `Membership`, so it's never counted
  toward `average_percent` or any per-member figure — callers that care whether an event tracks visitors at
  all should check `event.allow_visitors?`.
  """
  def by_member(event, actor, opts \\ []) do
    weeks = Keyword.get(opts, :weeks, @default_weeks)
    anchor = Keyword.get(opts, :anchor, SgAdmin.LocalDate.today())

    meetings =
      Groups.list_group_meetings!(
        actor: actor,
        query: [
          filter: [event_id: event.id, week_date: [less_than_or_equal: anchor]],
          sort: [week_date: :desc],
          limit: weeks
        ],
        load: [attendances: [:reason], meeting_attendance_groups: []]
      )
      |> Enum.sort_by(& &1.week_date, Date)

    context =
      case Keyword.get(opts, :managed_group_ids) do
        nil -> %{}
        ids -> %{ActorManagesMembershipGroup.context_key() => ids}
      end

    memberships =
      Groups.list_group_memberships!(
        actor: actor,
        context: context,
        query: [
          filter: [group_id: [in: EventScope.attendee_group_ids(event, actor)], active: true]
        ],
        load: [:profile, :group]
      )
      |> Enum.sort_by(& &1.profile.name)

    profile_ids = Enum.map(memberships, & &1.profile_id)
    visible_group_ids = memberships |> Enum.map(& &1.group_id) |> Enum.uniq()
    cross_by_profile = load_cross_event_attendances(profile_ids, meetings, actor)

    rows = Enum.map(memberships, &member_row(&1, meetings, cross_by_profile))
    unique_rows = Enum.uniq_by(rows, & &1.membership.profile_id)

    visitor_counts_by_group =
      meetings |> current_week_visitor_counts() |> add_present_guests(memberships, meetings)

    %{
      weeks: Enum.map(meetings, &week_summary(&1, memberships)),
      rows: unique_rows,
      average_percent: average(unique_rows),
      period_delta: period_delta(unique_rows, length(meetings)),
      alerts: alerts(unique_rows),
      absence_reasons: absence_reasons(unique_rows),
      absence_people: absence_people(unique_rows),
      group_tree: group_tree(rows, visitor_counts_by_group),
      current_week_visitor_count:
        visitor_counts_by_group |> Map.take(visible_group_ids) |> Map.values() |> Enum.sum()
    }
  end

  # Visitor headcounts, keyed by group_id, for the most recent meeting in the
  # window (one per attached `MeetingAttendanceGroup`). Visits aren't tied to
  # a profile, so summing across several weeks would conflate distinct
  # guests into one figure — only the current week's headcount means
  # anything.
  defp current_week_visitor_counts([]), do: %{}

  defp current_week_visitor_counts(meetings) do
    meetings
    |> List.last()
    |> Map.fetch!(:meeting_attendance_groups)
    |> Map.new(&{&1.group_id, &1.visitor_count})
  end

  # Named guests (`Membership.kind: :guest`) marked present in the latest
  # meeting count as visitors too, so registering a guest and bumping the
  # anonymous counter both end up in the same headcount.
  defp add_present_guests(counts, _memberships, []), do: counts

  defp add_present_guests(counts, memberships, meetings) do
    present_ids =
      meetings
      |> List.last()
      |> Map.fetch!(:attendances)
      |> MapSet.new(&(&1.status == :present && &1.profile_id))

    memberships
    |> Enum.filter(&(&1.kind == :guest and &1.profile_id in present_ids))
    |> Enum.frequencies_by(& &1.group_id)
    |> Map.merge(counts, fn _group_id, guests, anonymous -> guests + anonymous end)
  end

  # Batch-loads all attendance records for the given profile_ids across every
  # event/meeting within the current reporting window, so we can compute
  # cross-event absence streaks without N+1 queries. Returns a map of
  # %{profile_id => [%Attendance{meeting: %Meeting{}}]}.
  defp load_cross_event_attendances([], _meetings, _actor), do: %{}

  defp load_cross_event_attendances(profile_ids, meetings, actor) do
    cutoff =
      meetings
      |> Enum.map(& &1.week_date)
      |> Enum.min(Date, fn -> SgAdmin.LocalDate.today() end)

    Groups.list_meeting_attendances!(
      actor: actor,
      query: [filter: [profile_id: [in: profile_ids]]],
      load: [:meeting]
    )
    |> Enum.filter(&(Date.compare(&1.meeting.week_date, cutoff) != :lt))
    |> Enum.group_by(& &1.profile_id)
  end

  # True when the given group's roster opted out of this specific meeting
  # (see `MeetingAttendanceGroup.skipped?`) — a group attached to a shared,
  # organization-scoped meeting can mark its own participation as skipped
  # without affecting any other group attached to the same meeting.
  defp group_skipped?(meeting, group_id) do
    Enum.any?(meeting.meeting_attendance_groups, &(&1.group_id == group_id and &1.skipped?))
  end

  # Scoped to `memberships` (the actor's own visible memberships) rather
  # than every `Attendance` row on the meeting — an organization-scoped
  # event's `Meeting` is shared across every contributing group, so an
  # unscoped count would mix in other groups' marked/unmarked totals a
  # plain leader can't otherwise see anywhere else on this dashboard. A
  # membership whose group skipped this particular meeting is excluded from
  # both the numerator and denominator, same as `member_row/3`.
  defp week_summary(meeting, memberships) do
    relevant_profile_ids =
      memberships
      |> Enum.reject(&group_skipped?(meeting, &1.group_id))
      |> MapSet.new(& &1.profile_id)

    relevant_attendances =
      Enum.filter(meeting.attendances, &MapSet.member?(relevant_profile_ids, &1.profile_id))

    total = length(relevant_attendances)

    coverage_percent =
      if total > 0 do
        marked = Enum.count(relevant_attendances, &(&1.status != :unmarked))
        Float.round(marked / total * 100, 1)
      end

    %{date: meeting.week_date, coverage_percent: coverage_percent}
  end

  defp member_row(membership, meetings, cross_by_profile) do
    {statuses, reasons} =
      meetings
      |> Enum.map(fn meeting ->
        if group_skipped?(meeting, membership.group_id) do
          {:skipped, nil}
        else
          case Enum.find(meeting.attendances, &(&1.profile_id == membership.profile_id)) do
            %{status: status, reason: %{name: name}} -> {status, name}
            %{status: status} -> {status, nil}
            nil -> {:unmarked, nil}
          end
        end
      end)
      |> Enum.unzip()

    marked = Enum.reject(statuses, &(&1 in [:unmarked, :skipped]))
    present_count = Enum.count(marked, &(&1 == :present))
    meeting_count = length(marked)

    cross_attendances = Map.get(cross_by_profile, membership.profile_id, [])

    %{
      membership: membership,
      statuses: statuses,
      absence_reasons: reasons,
      present_count: present_count,
      meeting_count: meeting_count,
      percent: percent(present_count, meeting_count),
      last_status: List.last(statuses),
      absence_streak: absence_streak(statuses),
      cross_event_streak: cross_event_streak(cross_attendances)
    }
  end

  # Consecutive trailing absences/justified within this event only.
  defp absence_streak(statuses) do
    statuses
    |> Enum.reverse()
    |> Enum.take_while(&(&1 in [:absent, :justified]))
    |> length()
  end

  # Consecutive recent calendar weeks where the member was absent from at
  # least one meeting across *all* events — regardless of which event this
  # dashboard is showing.
  defp cross_event_streak(attendances) do
    attendances
    |> Enum.group_by(& &1.meeting.week_date)
    |> Enum.sort_by(fn {date, _} -> date end, {:desc, Date})
    |> Enum.map(fn {_date, atts} -> Enum.any?(atts, &(&1.status in [:absent, :justified])) end)
    |> Enum.take_while(& &1)
    |> length()
  end

  # reason => sorted names of the people who had it at least once.
  defp absence_people(rows) do
    rows
    |> Enum.flat_map(fn row ->
      row.absence_reasons
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
      |> Enum.map(&{&1, row.membership.profile.name})
    end)
    |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
    |> Map.new(fn {reason, names} -> {reason, Enum.sort(names)} end)
  end

  defp absence_reasons(rows) do
    rows
    |> Enum.flat_map(& &1.absence_reasons)
    |> Enum.reject(&is_nil/1)
    |> Enum.frequencies()
  end

  # Average attendance change between the first and second half of the window.
  # Returns nil when there are fewer than 2 weeks of data.
  defp period_delta(rows, week_count) do
    half = div(week_count, 2)
    if half < 1, do: nil, else: do_period_delta(rows, half, week_count - half)
  end

  defp do_period_delta(rows, half, second_len) do
    deltas =
      rows
      |> Enum.filter(& &1.percent)
      |> Enum.flat_map(fn row ->
        first = slice_percent(row.statuses, 0, half)
        second = slice_percent(row.statuses, half, second_len)
        if first && second, do: [second - first], else: []
      end)

    case deltas do
      [] -> nil
      _ -> Float.round(Enum.sum(deltas) / length(deltas), 1)
    end
  end

  defp slice_percent(statuses, start, len) do
    marked = statuses |> Enum.slice(start, len) |> Enum.reject(&(&1 in [:unmarked, :skipped]))

    if marked == [] do
      nil
    else
      Float.round(Enum.count(marked, &(&1 == :present)) / length(marked) * 100, 1)
    end
  end

  defp group_tree(rows, visitor_counts_by_group) do
    rows_by_group = Enum.group_by(rows, & &1.membership.group_id)
    group_ids = Map.keys(rows_by_group)

    groups_by_id =
      rows
      |> Enum.map(& &1.membership.group)
      |> Enum.uniq_by(& &1.id)
      |> Map.new(&{&1.id, &1})

    roots = Enum.filter(group_ids, &(groups_by_id[&1].parent_id not in group_ids))

    roots
    |> Enum.map(&group_node(&1, groups_by_id, rows_by_group, group_ids, visitor_counts_by_group))
    |> Enum.sort_by(& &1.group.name)
  end

  defp group_node(group_id, groups_by_id, rows_by_group, group_ids, visitor_counts_by_group) do
    node_rows = Map.get(rows_by_group, group_id, [])
    leader_names = node_rows |> Enum.map(& &1.membership) |> SgAdmin.Groups.Roles.leader_names()

    children =
      group_ids
      |> Enum.filter(&(groups_by_id[&1].parent_id == group_id))
      |> Enum.map(
        &group_node(&1, groups_by_id, rows_by_group, group_ids, visitor_counts_by_group)
      )
      |> Enum.sort_by(& &1.group.name)

    %{
      group: groups_by_id[group_id],
      leader_name: leader_names,
      rows: node_rows,
      present: Enum.count(node_rows, &(&1.last_status == :present)),
      absent: Enum.count(node_rows, &(&1.last_status == :absent)),
      justified: Enum.count(node_rows, &(&1.last_status == :justified)),
      unmarked: Enum.count(node_rows, &(&1.last_status in [:unmarked, nil])),
      skipped?: node_rows != [] and Enum.all?(node_rows, &(&1.last_status == :skipped)),
      average_percent: average(node_rows),
      visitor_count: Map.get(visitor_counts_by_group, group_id, 0),
      children: children
    }
  end

  defp percent(_present, 0), do: nil
  defp percent(present, total), do: Float.round(present / total * 100, 1)

  defp average(rows) do
    percents = rows |> Enum.map(& &1.percent) |> Enum.reject(&is_nil/1)

    case percents do
      [] -> nil
      _ -> Float.round(Enum.sum(percents) / length(percents), 1)
    end
  end

  # Each reason's rows are sorted worst-first (lowest percent / longest
  # streak) so the alert list surfaces the most urgent cases first instead
  # of falling back to the alphabetical membership order it inherits from
  # `rows`.
  defp alerts(rows) do
    low_attendance =
      rows
      |> Enum.filter(&AttendanceThresholds.low_attendance?(&1.percent))
      |> Enum.map(&%{membership: &1.membership, reason: :low_attendance, percent: &1.percent})
      |> Enum.sort_by(& &1.percent)

    low_profile_ids = MapSet.new(low_attendance, & &1.membership.profile_id)

    cross_event =
      rows
      |> Enum.filter(&(&1.cross_event_streak >= @cross_event_streak_alert))
      |> Enum.reject(&MapSet.member?(low_profile_ids, &1.membership.profile_id))
      |> Enum.map(
        &%{membership: &1.membership, reason: :cross_event_absence, streak: &1.cross_event_streak}
      )
      |> Enum.sort_by(&(-&1.streak))

    low_attendance ++ cross_event
  end
end
