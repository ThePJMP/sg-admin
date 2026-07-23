defmodule SgAdmin.Groups.AttendanceReport do
  @moduledoc """
  Builds the activity-by-week attendance percentage table used by the zone/network
  dashboards (PLAN.md step 9). Not an Ash resource — just a read-only aggregation
  over `Meeting`/`Attendance` for a given list of activities.
  """

  alias SgAdmin.Groups

  @default_weeks 8

  @doc """
  For each activity, returns its last `weeks` meetings (oldest to newest) with the
  attendance percentage for that week, plus the activity's overall average across
  those meetings.

      [
        %{
          activity: %Activity{},
          weeks: [%{week_date: ~D[...], percent: 80.0}, ...],
          average_percent: 82.0
        },
        ...
      ]

  Activities with no meetings yet get `weeks: []` and `average_percent: nil`.
  """
  def by_group(activities, actor, weeks \\ @default_weeks) do
    Enum.map(activities, fn activity ->
      meetings =
        Groups.list_activity_meetings!(
          actor: actor,
          query: [filter: [activity_id: activity.id], sort: [week_date: :desc], limit: weeks],
          load: [:attendances]
        )
        |> Enum.sort_by(& &1.week_date, Date)

      week_rows =
        Enum.map(meetings, fn meeting ->
          %{week_date: meeting.week_date, percent: attendance_percent(meeting.attendances)}
        end)

      %{
        activity: activity,
        weeks: week_rows,
        average_percent: average(week_rows)
      }
    end)
  end

  defp attendance_percent([]), do: nil

  defp attendance_percent(attendances) do
    present = Enum.count(attendances, &(&1.status == :present))
    Float.round(present / length(attendances) * 100, 1)
  end

  defp average(week_rows) do
    percents = week_rows |> Enum.map(& &1.percent) |> Enum.reject(&is_nil/1)

    case percents do
      [] -> nil
      _ -> Float.round(Enum.sum(percents) / length(percents), 1)
    end
  end
end
