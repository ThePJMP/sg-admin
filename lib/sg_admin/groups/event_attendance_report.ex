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

  @default_weeks 6
  @low_attendance_threshold 65.0

  @doc """
  For the given event's organizing group's active memberships, returns each
  member's last `weeks` attendance statuses (oldest to newest) across this
  event's `Meeting`s, plus their overall percentage.

      %{
        weeks: [~D[...], ...],
        rows: [
          %{
            membership: %Membership{},
            statuses: [:present, :absent, ...],
            present_count: 5,
            meeting_count: 6,
            percent: 83.3,
            last_status: :present
          },
          ...
        ],
        average_percent: 78.2,
        alerts: [%{membership: %Membership{}, reason: :low_attendance, percent: 48.0}, ...]
      }

  Members with no meetings yet get `statuses: []` and `percent: nil`, and are
  excluded from `average_percent` and low-attendance alerts.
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
        query: [filter: [group_id: event.group_id, active: true]],
        load: [:profile]
      )
      |> Enum.sort_by(& &1.profile.name)

    rows = Enum.map(memberships, &member_row(&1, meetings))

    %{
      weeks: Enum.map(meetings, & &1.week_date),
      rows: rows,
      average_percent: average(rows),
      alerts: alerts(rows)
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
