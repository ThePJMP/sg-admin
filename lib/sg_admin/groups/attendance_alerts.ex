defmodule SgAdmin.Groups.AttendanceAlerts do
  @moduledoc """
  Identifies, for a set of managed groups, which people a leader should
  contact and why — the engine behind the Alertas screen (PLAN.md Etapa 6).
  Read-only aggregation, not an Ash resource; batch-loads to avoid N+1.

  Starts from a *profile* and looks across *every tracked event that applies
  to them* (their groups' own events plus shared ancestor/organization
  events). For each such event, inside the configured window:

    * `base?` — the person attended (`:present`) that event at least once.
      "Quien nunca fue al culto no dejó de ir."
    * `streak` — trailing consecutive absences. `:unmarked` neither counts
      nor breaks it (a missing record is the leader's problem); a `:justified`
      absence breaks it or counts toward it per its `AbsenceReason.breaks_streak?`
      (PLAN.md Etapa 8) — one with no reason on record breaks it, matching the
      old global default; `:present` breaks it.
    * `fallen?` — `base?` and `streak >= consecutive_absences_threshold`.

  Classification per profile:

    * `:disconnecting` — has events with a base line and **all** of them are
      fallen. Action: call this week.
    * `:dropped_event` — some fallen, at least one still active. Action: ask
      what changed; it might be a scheduling clash.

  `:no_data` is reported separately, never as an absence: profiles whose
  most recent status in some applicable event is `:unmarked`.

  `:followups` is a quieter, separate list — people who *don't* hit an
  alert level but have been away from an event for `@followup_weeks`+
  weeks running **with a reason on record** (`:justified` or `:absent`
  with an `absence_reason`). The leader is already marking every week and
  knows why; the point of surfacing it is that their own leader up the
  chain may not, and a long absence — even one the person keeps sending
  word about — is worth a check. Never overlaps `alerts`: a profile with
  any alert level is left off this list.

  This is *not* the low-attendance-percentage indicator — that stays in
  `EventAttendanceReport.alerts/1` for the group detail view. Someone at
  60% who came last week doesn't need a call; someone at 80% who's been
  gone three weeks does.
  """
  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.AttendanceAlertSettings
  alias SgAdmin.Groups.TrackedEvents

  @actions %{
    disconnecting: "Llamar esta semana.",
    dropped_event: "Preguntar qué cambió; puede ser horario."
  }

  # Consecutive missed weeks on one event before it shows up as a followup.
  @followup_weeks 2

  @doc """
  Builds the alert set for `group_ids` — the subtree a leader manages
  (network leader → the whole network; group leader → their group). The
  caller is trusted to pass an already-authorized list; reads here run
  unauthorized and scope purely by `group_ids`.

  Options:

    * `:settings` — an `AttendanceAlertSettings` struct. Defaults to the
      organization's stored settings.
    * `:anchor` — the most recent week to include. Defaults to today.
  """
  def for_groups(group_ids, opts \\ [])

  def for_groups([], _opts) do
    %{
      alerts: [],
      no_data: [],
      followups: [],
      newcomers: [],
      silent_groups: [],
      settings: %AttendanceAlertSettings{}
    }
  end

  def for_groups(group_ids, opts) do
    anchor = Keyword.get(opts, :anchor, SgAdmin.LocalDate.today())

    memberships = load_memberships(group_ids)
    settings = Keyword.get_lazy(opts, :settings, fn -> resolve_settings(memberships) end)

    cutoff = Date.beginning_of_week(Date.add(anchor, -7 * settings.window_weeks))

    events_by_group = events_by_group(memberships)
    all_events = events_by_group |> Map.values() |> List.flatten() |> Enum.uniq_by(& &1.id)
    meetings_by_event = meetings_by_event(all_events, cutoff, anchor)

    memberships_by_profile = Enum.group_by(memberships, & &1.profile_id)

    evaluations =
      Enum.map(memberships_by_profile, fn {_profile_id, profile_memberships} ->
        evaluate_profile(
          profile_memberships,
          events_by_group,
          meetings_by_event,
          settings,
          anchor
        )
      end)

    %{
      alerts: evaluations |> Enum.filter(& &1.level) |> sort_alerts(),
      no_data: evaluations |> Enum.filter(&(&1.no_data_events != [])) |> Enum.map(&no_data_row/1),
      followups:
        evaluations
        |> Enum.filter(&(&1.followup_events != []))
        |> Enum.map(&followup_row/1)
        |> sort_followups(),
      newcomers:
        if(settings.watch_newcomers?,
          do: evaluations |> Enum.filter(& &1.newcomer?) |> Enum.map(&newcomer_row/1),
          else: []
        ),
      silent_groups:
        if(settings.notify_network_leader_on_silence?,
          do:
            silent_groups(events_by_group, groups_by_id(memberships), group_ids, cutoff, anchor),
          else: []
        ),
      settings: settings
    }
  end

  # Groups with a tracked event that have recorded no marked attendance for
  # the whole window — a network leader should notice before it drifts
  # (PLAN.md Etapa 7). A mark counts for the group whose roster it came from
  # (`source_meeting_attendance_group`), so an org-wide event's attendance is
  # attributed to each group that took it, not just to meetings the group
  # itself organizes.
  defp silent_groups(events_by_group, groups_by_id, group_ids, cutoff, anchor) do
    tracked =
      for {gid, events} <- events_by_group, events != [], do: Map.fetch!(groups_by_id, gid)

    last_seen =
      Groups.list_meeting_attendances!(
        authorize?: false,
        query: [
          filter: [
            meeting: [week_date: [greater_than_or_equal: cutoff]],
            status: [in: [:present, :absent, :justified]],
            or: [
              [meeting: [group_id: [in: group_ids]]],
              [source_meeting_attendance_group: [group_id: [in: group_ids]]]
            ]
          ],
          load: [:meeting, :source_meeting_attendance_group]
        ]
      )
      |> Enum.group_by(&attributed_group_id/1)
      |> Map.new(fn {gid, atts} ->
        {gid, atts |> Enum.map(& &1.meeting.week_date) |> Enum.max(Date)}
      end)

    for group <- tracked, is_nil(Map.get(last_seen, group.id)) do
      %{group: group, weeks: weeks_between(cutoff, anchor)}
    end
    |> Enum.sort_by(& &1.group.name)
  end

  defp attributed_group_id(%{source_meeting_attendance_group: %{group_id: group_id}}),
    do: group_id

  defp attributed_group_id(%{meeting: %{group_id: group_id}}), do: group_id

  defp groups_by_id(memberships) do
    memberships |> Enum.map(& &1.group) |> Map.new(&{&1.id, &1})
  end

  defp weeks_between(from, to), do: max(div(Date.diff(to, from), 7), 1)

  # --- loading ---------------------------------------------------------------

  defp load_memberships(group_ids) do
    Groups.list_group_memberships!(
      authorize?: false,
      query: [
        filter: [group_id: [in: group_ids], active: true],
        load: [:profile, group: [:parent, :group_type]]
      ]
    )
  end

  defp resolve_settings([]), do: %AttendanceAlertSettings{}

  defp resolve_settings([membership | _]) do
    case Groups.get_organization(membership.group.organization_id, authorize?: false) do
      {:ok, %{attendance_alert_settings: %AttendanceAlertSettings{} = settings}} -> settings
      _ -> %AttendanceAlertSettings{}
    end
  end

  # Every tracked event each distinct group in the roster contributes to
  # (read-only; see `TrackedEvents.applicable/2`).
  defp events_by_group(memberships) do
    memberships
    |> Enum.map(& &1.group)
    |> Enum.uniq_by(& &1.id)
    |> Map.new(&{&1.id, TrackedEvents.applicable(&1, authorize?: false)})
  end

  defp meetings_by_event([], _cutoff, _anchor), do: %{}

  defp meetings_by_event(events, cutoff, anchor) do
    event_ids = Enum.map(events, & &1.id)

    Groups.list_group_meetings!(
      authorize?: false,
      query: [
        filter: [
          event_id: [in: event_ids],
          week_date: [greater_than_or_equal: cutoff, less_than_or_equal: anchor]
        ],
        sort: [week_date: :asc],
        load: [attendances: [:marked_by, :reason, source_meeting_attendance_group: []]]
      ]
    )
    |> Enum.group_by(& &1.event_id)
  end

  # --- evaluation ----------------------------------------------------------

  # Someone counts as a newcomer for `@newcomer_weeks` weeks after joining.
  @newcomer_weeks 8
  @newcomer_absences 2

  defp evaluate_profile(profile_memberships, events_by_group, meetings_by_event, settings, anchor) do
    profile = hd(profile_memberships).profile

    events =
      profile_memberships
      |> Enum.flat_map(&Map.get(events_by_group, &1.group_id, []))
      |> Enum.uniq_by(& &1.id)

    per_event =
      Enum.map(events, fn event ->
        entries = profile_entries(profile.id, Map.get(meetings_by_event, event.id, []))
        statuses = Enum.map(entries, & &1.status)

        %{
          event: event,
          base?: :present in statuses,
          streak: trailing_absence_streak(entries),
          latest_unmarked?:
            List.last(statuses) in [:unmarked, :skipped] and not too_early?(entries, anchor),
          away_run: trailing_away_run(entries),
          last_absence_on:
            entries |> trailing_away_run() |> List.last() |> then(&(&1 && &1.week_date)),
          absences: Enum.count(statuses, &(&1 in [:absent, :justified]))
        }
      end)

    based = Enum.filter(per_event, & &1.base?)
    fallen = Enum.filter(based, &(&1.streak >= settings.consecutive_absences_threshold))
    still_active = based -- fallen

    level =
      cond do
        based != [] and length(fallen) == length(based) -> :disconnecting
        fallen != [] -> :dropped_event
        true -> nil
      end

    joined_at = profile_memberships |> Enum.map(& &1.inserted_at) |> Enum.min(DateTime)
    total_absences = per_event |> Enum.map(& &1.absences) |> Enum.sum()

    %{
      profile: profile,
      membership: display_membership(profile_memberships),
      level: level,
      events: Enum.map(fallen, &%{event: &1.event, weeks: &1.streak}),
      active_events: Enum.map(still_active, & &1.event),
      # Newest missed week; lets `AbsenceBoard` re-open an alert if they miss again after a contact.
      last_absence_on:
        per_event
        |> Enum.map(& &1.last_absence_on)
        |> Enum.reject(&is_nil/1)
        |> Enum.max(Date, fn -> nil end),
      action: level && @actions[level],
      no_data_events: per_event |> Enum.filter(& &1.latest_unmarked?) |> Enum.map(& &1.event),
      followup_events: followup_events(per_event, level),
      newcomer?:
        is_nil(level) and newcomer_joined?(joined_at, anchor) and
          total_absences >= @newcomer_absences,
      joined_at: joined_at,
      newcomer_absences: total_absences
    }
  end

  defp newcomer_joined?(nil, _anchor), do: false

  defp newcomer_joined?(%DateTime{} = joined_at, anchor) do
    Date.diff(anchor, SgAdmin.LocalDate.from_utc(joined_at)) <= @newcomer_weeks * 7
  end

  defp newcomer_row(evaluation) do
    %{
      profile: evaluation.profile,
      membership: evaluation.membership,
      joined_at: SgAdmin.LocalDate.from_utc(evaluation.joined_at),
      absences: evaluation.newcomer_absences
    }
  end

  # People with an alert level already get a "call this week" — the reason
  # nuance can wait. Followups are for the ones who slip between the alert
  # levels: away long enough to notice, but the leader is on it (a reason
  # is on record).
  defp followup_events(_per_event, level) when not is_nil(level), do: []

  defp followup_events(per_event, _level) do
    per_event
    |> Enum.filter(fn e ->
      e.base? and length(e.away_run) >= @followup_weeks and Enum.any?(e.away_run, & &1.reason)
    end)
    |> Enum.map(fn e ->
      %{
        event: e.event,
        weeks: length(e.away_run),
        reason: dominant_reason(e.away_run),
        marked_by: latest_marker(e.away_run)
      }
    end)
  end

  # Mon–Tue the pre-generated current-week meeting is simply not captured yet;
  # that is the leader's normal rhythm, not missing data.
  defp too_early?(entries, anchor) do
    List.last(entries).week_date == Date.beginning_of_week(anchor) and
      Date.day_of_week(anchor) < 3
  end

  defp profile_entries(profile_id, meetings) do
    Enum.map(meetings, fn meeting ->
      case Enum.find(meeting.attendances, &(&1.profile_id == profile_id)) do
        %{source_meeting_attendance_group: %{skipped?: true}} ->
          %{
            status: :skipped,
            reason: nil,
            breaks_streak?: nil,
            marked_by: nil,
            week_date: meeting.week_date
          }

        %{status: status} = attendance ->
          %{
            status: status,
            reason: reason_name(attendance),
            breaks_streak?: reason_breaks_streak?(attendance),
            marked_by: marker_name(attendance),
            week_date: meeting.week_date
          }

        nil ->
          %{
            status: :unmarked,
            reason: nil,
            breaks_streak?: nil,
            marked_by: nil,
            week_date: meeting.week_date
          }
      end
    end)
  end

  defp reason_name(%{reason: %{name: name}}), do: name
  defp reason_name(_), do: nil

  defp reason_breaks_streak?(%{reason: %{breaks_streak?: value}}), do: value
  defp reason_breaks_streak?(_), do: nil

  defp marker_name(%{marked_by: %{name: name}}), do: name
  defp marker_name(_), do: nil

  # `:unmarked` is skipped (neither counts nor breaks). A `:justified` absence
  # breaks the streak when its reason `breaks_streak?` (or has no reason on
  # record — historical rows, matching the old default) and counts toward it
  # otherwise. `:present` breaks. `:absent` counts. (PLAN.md Etapa 8.)
  defp trailing_absence_streak(entries) do
    entries
    |> Enum.reverse()
    |> Enum.reduce_while(0, fn
      %{status: status}, acc when status in [:unmarked, :skipped] -> {:cont, acc}
      %{status: :absent}, acc -> {:cont, acc + 1}
      %{status: :justified, breaks_streak?: false}, acc -> {:cont, acc + 1}
      %{status: :justified}, acc -> {:halt, acc}
      %{status: :present}, acc -> {:halt, acc}
      _other, acc -> {:halt, acc}
    end)
  end

  # Trailing run of consecutive missed weeks (`:absent` or `:justified`),
  # most recent first, `:unmarked` skipped, `:present` stops it. Unlike
  # `trailing_absence_streak` this ignores each reason's `breaks_streak?` — a
  # long absence is worth a look whether or not the person keeps sending
  # word. Returns the run's entries, oldest first.
  defp trailing_away_run(entries) do
    entries
    |> Enum.reverse()
    |> Enum.reduce_while([], fn
      %{status: status}, acc when status in [:unmarked, :skipped] ->
        {:cont, acc}

      %{status: status} = entry, acc when status in [:absent, :justified] ->
        {:cont, [entry | acc]}

      _present_or_other, acc ->
        {:halt, acc}
    end)
  end

  defp dominant_reason(run) do
    run
    |> Enum.map(& &1.reason)
    |> Enum.reject(&is_nil/1)
    |> Enum.frequencies()
    |> Enum.max_by(fn {_reason, count} -> count end, fn -> {nil, 0} end)
    |> elem(0)
  end

  defp latest_marker(run) do
    run |> Enum.reverse() |> Enum.find_value(& &1.marked_by)
  end

  # The membership shown next to the alert — prefer a group that holds
  # direct members (a real small group) over a container type, then the
  # alphabetically-first, so the row names a group a leader can act on.
  defp display_membership(memberships) do
    Enum.min_by(memberships, &{(container?(&1.group) && 1) || 0, &1.group.name})
  end

  defp container?(%{group_type: %{settings: %{allow_direct_members?: false}}}), do: true
  defp container?(_group), do: false

  defp no_data_row(evaluation) do
    %{
      profile: evaluation.profile,
      membership: evaluation.membership,
      events: evaluation.no_data_events
    }
  end

  defp followup_row(evaluation) do
    %{
      profile: evaluation.profile,
      membership: evaluation.membership,
      events: Enum.sort_by(evaluation.followup_events, &(-&1.weeks))
    }
  end

  defp sort_followups(rows) do
    Enum.sort_by(rows, fn row ->
      max_weeks = row.events |> Enum.map(& &1.weeks) |> Enum.max(fn -> 0 end)
      {-max_weeks, row.profile.name}
    end)
  end

  defp sort_alerts(alerts) do
    Enum.sort_by(alerts, fn a ->
      max_weeks = a.events |> Enum.map(& &1.weeks) |> Enum.max(fn -> 0 end)
      {level_rank(a.level), -max_weeks, a.profile.name}
    end)
  end

  defp level_rank(:disconnecting), do: 0
  defp level_rank(:dropped_event), do: 1
end
