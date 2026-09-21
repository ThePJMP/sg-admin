defmodule SgAdmin.Groups.PersonAttendance do
  @moduledoc """
  A person's six-week attendance, **broken out per event** (PLAN.md Etapa 7,
  discussion on `design_handoff_asistencia` §7). Read-only aggregation.

  Church attendance never blends across events: a Sunday service and a
  midweek prayer meeting have structurally different baselines, and the
  *divergence* between them ("still at the house group, stopped coming to
  the service") is the most useful pastoral signal — a blended percentage
  hides exactly that. So this returns:

    * `events` — one entry per event that applies to the person, each with
      its own six-week strip, %, and trailing absence streak.
    * `reference` — the entry to headline: the `defines_presence?` event for
      the person's group type, or (unset) the one with the most meetings.
    * `divergence` — set when the person has fallen off one event
      (streak >= threshold, with a base line) while still active in another.
  """
  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.AttendanceAlertSettings
  alias SgAdmin.Groups.Queries.AncestorSharedEventByType

  @weeks 6

  def by_event(profile_id, actor) do
    cutoff = Date.beginning_of_week(Date.add(SgAdmin.LocalDate.today(), -7 * (@weeks - 1)))

    memberships =
      Groups.list_group_memberships!(
        actor: actor,
        query: [filter: [profile_id: profile_id, active: true], load: [:group]]
      )

    events = applicable_events(memberships, actor)
    settings = resolve_settings(memberships)

    entries =
      events
      |> Enum.map(&event_pulse(&1, profile_id, actor, cutoff))
      |> Enum.sort_by(&{!&1.event.defines_presence?, -&1.meeting_count})

    reference =
      Enum.find(entries, & &1.event.defines_presence?) ||
        Enum.max_by(entries, & &1.meeting_count, fn -> nil end)

    fallen =
      Enum.filter(entries, &(&1.base? and &1.streak >= settings.consecutive_absences_threshold))

    active =
      Enum.filter(entries, &(&1.base? and &1.streak < settings.consecutive_absences_threshold))

    divergence = if fallen != [] and active != [], do: %{dropped: fallen, kept: active}, else: nil

    %{events: entries, reference: reference, divergence: divergence}
  end

  # --- pieces --------------------------------------------------------

  defp applicable_events(memberships, actor) do
    memberships
    |> Enum.map(& &1.group)
    |> Enum.uniq_by(& &1.id)
    |> Enum.flat_map(fn group ->
      own =
        Groups.list_events!(
          actor: actor,
          query: [filter: [group_id: group.id, tracks_attendance?: true]]
        )

      shared =
        AncestorSharedEventByType.find_with_org_fallback(
          group.parent_id,
          group.group_type_id,
          group.organization_id
        )

      shared ++ own
    end)
    |> Enum.uniq_by(& &1.id)
    |> Ash.load!([:group, :organization], actor: actor, authorize?: false)
  end

  defp event_pulse(event, profile_id, actor, cutoff) do
    statuses =
      Groups.list_group_meetings!(
        actor: actor,
        query: [
          filter: [event_id: event.id, week_date: [greater_than_or_equal: cutoff]],
          sort: [week_date: :asc]
        ],
        load: [attendances: [source_meeting_attendance_group: []]]
      )
      |> Enum.map(fn meeting ->
        case Enum.find(meeting.attendances, &(&1.profile_id == profile_id)) do
          %{source_meeting_attendance_group: %{skipped?: true}} -> :skipped
          %{status: status} -> status
          nil -> :unmarked
        end
      end)

    marked = Enum.reject(statuses, &(&1 in [:unmarked, :skipped]))
    present = Enum.count(marked, &(&1 == :present))

    %{
      event: event,
      statuses: statuses,
      present_count: present,
      meeting_count: length(marked),
      percent: if(marked == [], do: nil, else: round(present / length(marked) * 100)),
      streak: trailing_absence_streak(statuses),
      base?: :present in statuses
    }
  end

  defp trailing_absence_streak(statuses) do
    statuses
    |> Enum.reverse()
    |> Enum.reduce_while(0, fn
      status, acc when status in [:unmarked, :skipped] -> {:cont, acc}
      status, acc when status in [:absent, :justified] -> {:cont, acc + 1}
      _present, acc -> {:halt, acc}
    end)
  end

  defp resolve_settings([]), do: %AttendanceAlertSettings{}

  defp resolve_settings([membership | _]) do
    case Groups.get_organization(membership.group.organization_id, authorize?: false) do
      {:ok, %{attendance_alert_settings: %AttendanceAlertSettings{} = settings}} -> settings
      _ -> %AttendanceAlertSettings{}
    end
  end
end
