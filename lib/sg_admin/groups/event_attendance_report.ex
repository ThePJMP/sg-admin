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
  alias SgAdminWeb.Helpers.EventScope

  @default_weeks 6
  @low_attendance_threshold 65.0

  @doc """
  For the given event's contributing group(s) active memberships — one
  organizing group for a group-scoped event, or the union of every attached
  `MeetingAttendanceGroup` roster for an organization-scoped event (see
  `SgAdminWeb.Helpers.EventScope.attendee_group_ids/2`) — returns each
  member's last `weeks` attendance statuses (oldest to newest) across this
  event's `Meeting`s, plus their overall percentage.

      %{
        weeks: [~D[...], ...],
        rows: [
          %{
            membership: %Membership{group: %Group{}},
            statuses: [:present, :absent, ...],
            present_count: 5,
            meeting_count: 6,
            percent: 83.3,
            last_status: :present
          },
          ...
        ],
        average_percent: 78.2,
        alerts: [%{membership: %Membership{}, reason: :low_attendance, percent: 48.0}, ...],
        group_tree: [
          %{
            group: %Group{},
            leader_name: "Elba Martínez",
            rows: [...],
            present: 4,
            absent: 0,
            justified: 1,
            unmarked: 0,
            children: [%{group: ..., rows: [...], children: [...]}, ...]
          },
          ...
        ]
      }

  Members with no meetings yet get `statuses: []` and `percent: nil`, and are
  excluded from `average_percent` and low-attendance alerts.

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
  flat table.
  """
  def by_member(event, actor, weeks \\ @default_weeks) do
    meetings =
      Groups.list_group_meetings!(
        actor: actor,
        query: [filter: [event_id: event.id], sort: [week_date: :desc], limit: weeks],
        load: [:attendances]
      )
      |> Enum.sort_by(& &1.week_date, Date)

    memberships =
      Groups.list_group_memberships!(
        actor: actor,
        query: [filter: [group_id: [in: EventScope.attendee_group_ids(event, actor)], active: true]],
        load: [:profile, :group]
      )
      |> Enum.sort_by(& &1.profile.name)

    rows = Enum.map(memberships, &member_row(&1, meetings))
    unique_rows = Enum.uniq_by(rows, & &1.membership.profile_id)

    %{
      weeks: Enum.map(meetings, & &1.week_date),
      rows: unique_rows,
      average_percent: average(unique_rows),
      alerts: alerts(unique_rows),
      group_tree: group_tree(rows)
    }
  end

  defp group_tree(rows) do
    rows_by_group = Enum.group_by(rows, & &1.membership.group_id)
    group_ids = Map.keys(rows_by_group)

    groups_by_id =
      rows
      |> Enum.map(& &1.membership.group)
      |> Enum.uniq_by(& &1.id)
      |> Map.new(&{&1.id, &1})

    roots = Enum.filter(group_ids, &(groups_by_id[&1].parent_id not in group_ids))

    roots
    |> Enum.map(&group_node(&1, groups_by_id, rows_by_group, group_ids))
    |> Enum.sort_by(& &1.group.name)
  end

  defp group_node(group_id, groups_by_id, rows_by_group, group_ids) do
    node_rows = Map.get(rows_by_group, group_id, [])
    leader = Enum.find(node_rows, &(&1.membership.role in [:leader, :sub_leader, :coordinator]))

    children =
      group_ids
      |> Enum.filter(&(groups_by_id[&1].parent_id == group_id))
      |> Enum.map(&group_node(&1, groups_by_id, rows_by_group, group_ids))
      |> Enum.sort_by(& &1.group.name)

    %{
      group: groups_by_id[group_id],
      leader_name: leader && leader.membership.profile.name,
      rows: node_rows,
      present: Enum.count(node_rows, &(&1.last_status == :present)),
      absent: Enum.count(node_rows, &(&1.last_status == :absent)),
      justified: Enum.count(node_rows, &(&1.last_status == :justified)),
      unmarked: Enum.count(node_rows, &(&1.last_status in [:unmarked, nil])),
      children: children
    }
  end

  defp member_row(membership, meetings) do
    statuses =
      Enum.map(meetings, fn meeting ->
        case Enum.find(meeting.attendances, &(&1.profile_id == membership.profile_id)) do
          %{status: status} -> status
          nil -> :unmarked
        end
      end)

    marked = Enum.reject(statuses, &(&1 == :unmarked))
    present_count = Enum.count(marked, &(&1 == :present))
    meeting_count = length(marked)

    %{
      membership: membership,
      statuses: statuses,
      present_count: present_count,
      meeting_count: meeting_count,
      percent: percent(present_count, meeting_count),
      last_status: List.last(statuses)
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

  defp alerts(rows) do
    rows
    |> Enum.filter(&(&1.percent && &1.percent < @low_attendance_threshold))
    |> Enum.map(&%{membership: &1.membership, reason: :low_attendance, percent: &1.percent})
  end
end
