defmodule SgAdmin.Groups.NetworkAttendancePanel do
  @moduledoc """
  Assembles the network panel shown at `/` for a leader (PLAN.md Etapa 3,
  README §2). Read-only aggregation, not an Ash resource.

  Everything on this panel is **scoped to one event**. Averaging across
  different events produces a number that moves when an admin attaches a new
  event to a group type, not when people change behaviour — so the caller
  always picks one event (the `defines_presence?` one by default) and every
  figure here is computed against it alone.

  Leans on the already-tested `EventAttendanceReport` (per-group roll-up,
  absence reasons, period delta) and `AttendanceAlerts` (person-level
  streak alerts) rather than recomputing that math.

  `build/3` takes the `Group` structs the actor leads (already authorized by
  the caller) and returns:

      %{
        events: [%{event: %Event{}, group_count: 6}, ...],   # the <select>
        selected_event: %Event{} | nil,
        period: "6w",
        compliance_week: ~D[...],
        kpis: %{
          event_attendance: 74.0, event_attendance_delta: -3.1,
          groups_reported: {5, 6},
          people_in_alert: 4
        },
        compliance: [
          %{group: %Group{}, leader_name: "…", type_name: "Grupo",
            average_percent: 71.0, present: 7, absent: 2, justified: 1,
            unmarked: 0, reported?: true},
          ...
        ],
        ranking: [%{name: "…", percent: 82.0}, ...],          # desc
        alerts: %{alerts: [...], no_data: [...], settings: %AttendanceAlertSettings{}},
        absence_reasons: %{illness: 3, ...},
        absences_without_reason: 5
      }
  """

  alias SgAdmin.Groups
  alias SgAdmin.Groups.{AttendanceAlerts, EventAttendanceReport}
  alias SgAdmin.Groups.Queries.{AncestorSharedEventByType, GroupSubtree}
  require Ash.Query

  @periods %{"6w" => 6, "3m" => 13, "12m" => 52}

  @doc "The period toggle options, `key => weeks`."
  def periods, do: @periods

  def build(scope_groups, actor, opts \\ [])

  def build([], _actor, _opts), do: empty()

  def build(scope_groups, actor, opts) do
    period = if Map.has_key?(@periods, opts[:period]), do: opts[:period], else: "6w"
    weeks = @periods[period]

    compliance_week =
      case opts[:compliance_week] do
        %Date{} = d -> Date.beginning_of_week(d)
        _ -> Date.beginning_of_week(SgAdmin.LocalDate.today())
      end

    subtree_groups = subtree_groups(scope_groups)
    subtree_ids = Enum.map(subtree_groups, & &1.id)

    events = panel_events(subtree_groups, actor)
    selected = pick_event(events, opts[:event_id])
    alerts = AttendanceAlerts.for_groups(subtree_ids)

    base = %{
      events: events,
      selected_event: selected && selected.event,
      period: period,
      compliance_week: compliance_week,
      alerts: alerts
    }

    metrics =
      case selected do
        nil -> empty_metrics()
        %{event: event} -> event_metrics(event, actor, weeks, compliance_week, alerts)
      end

    Map.merge(base, metrics)
  end

  # --- events ---------------------------------------------------------------

  # Every active, tracked event any group in the subtree contributes to —
  # its own tracked events plus shared ancestor/organization events reached
  # by type. `group_count` is how many subtree groups auto-report into it
  # (those whose type is the event's `reporting_group_type_id`), so the
  # <select> can show "Culto dominical · 6 grupos".
  defp panel_events(subtree_groups, actor) do
    type_counts = Enum.frequencies_by(subtree_groups, & &1.group_type_id)

    subtree_groups
    |> Enum.flat_map(&applicable_events(&1, actor))
    |> Enum.uniq_by(& &1.id)
    |> Ash.load!([:group, :organization], actor: actor, authorize?: false)
    |> Enum.map(fn event ->
      %{
        event: event,
        group_count: Map.get(type_counts, event.reporting_group_type_id, 0),
        label: event_label(event)
      }
    end)
    |> Enum.sort_by(fn e -> {!e.event.defines_presence?, e.label} end)
  end

  defp event_label(%{title: title}) when is_binary(title) and title != "", do: title
  defp event_label(%{group: %{name: name}}) when is_binary(name), do: name
  defp event_label(%{organization: %{name: name}}) when is_binary(name), do: name
  defp event_label(_), do: "Evento"

  defp applicable_events(group, actor) do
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

    Enum.uniq_by(shared ++ own, & &1.id)
  end

  defp pick_event([], _requested), do: nil

  defp pick_event(events, requested) do
    Enum.find(events, &(&1.event.id == requested)) ||
      Enum.find(events, & &1.event.defines_presence?) ||
      List.first(events)
  end

  # --- per-event metrics ---------------------------------------------------

  defp event_metrics(event, actor, weeks, compliance_week, alerts) do
    event = Ash.load!(event, [:group, :organization], actor: actor, authorize?: false)
    report = EventAttendanceReport.by_member(event, actor, weeks: weeks)
    week_report = EventAttendanceReport.by_member(event, actor, weeks: 1, anchor: compliance_week)

    period_nodes = flatten_tree(report.group_tree)
    week_nodes = flatten_tree(week_report.group_tree) |> Map.new(&{&1.group.id, &1})
    type_names = type_names(period_nodes)

    # `week_report` falls back to the most recent meeting on or before the
    # selected week, so its date can be an earlier week — the compliance
    # table is then showing a stale week and the view flags it.
    week_meeting_date =
      case week_report.weeks do
        [%{date: date} | _] -> date
        _ -> nil
      end

    compliance =
      period_nodes
      |> Enum.map(fn node ->
        week =
          Map.get(week_nodes, node.group.id, %{
            present: 0,
            absent: 0,
            justified: 0,
            unmarked: 0,
            skipped?: false
          })

        reported? =
          week.present + week.absent + week.justified > 0 or Map.get(week, :skipped?, false)

        %{
          group: node.group,
          leader_name: node.leader_name,
          type_name: Map.get(type_names, node.group.group_type_id),
          average_percent: node.average_percent,
          present: week.present,
          absent: week.absent,
          justified: week.justified,
          unmarked: week.unmarked,
          skipped?: Map.get(week, :skipped?, false),
          reported?: reported?
        }
      end)
      |> Enum.sort_by(& &1.group.name)

    ranking =
      period_nodes
      |> Enum.map(&%{name: &1.group.name, percent: &1.average_percent})
      |> Enum.sort_by(&{is_nil(&1.percent), -(&1.percent || 0)})

    reported_count = Enum.count(compliance, & &1.reported?)
    marked = compliance |> Enum.map(&(&1.present + &1.absent + &1.justified)) |> Enum.sum()
    listed = marked + (compliance |> Enum.map(& &1.unmarked) |> Enum.sum())

    %{
      kpis: %{
        event_attendance: report.average_percent,
        event_attendance_delta: report.period_delta,
        groups_reported: {reported_count, length(compliance)},
        # Marks taken vs people listed this week, so a partial capture isn't read as a full one.
        coverage: {marked, listed},
        incomplete_groups: Enum.count(compliance, &(&1.reported? and &1.unmarked > 0)),
        people_in_alert: length(alerts.alerts)
      },
      compliance: compliance,
      compliance_meeting_date: week_meeting_date,
      ranking: ranking,
      absence_reasons: report.absence_reasons,
      absence_people: report.absence_people,
      absences_without_reason: absences_without_reason(report.rows)
    }
  end

  defp absences_without_reason(rows) do
    Enum.reduce(rows, 0, fn row, acc ->
      acc + Enum.count(row.statuses, &(&1 == :absent))
    end)
  end

  defp type_names(nodes) do
    type_ids =
      nodes |> Enum.map(& &1.group.group_type_id) |> Enum.uniq() |> Enum.reject(&is_nil/1)

    if type_ids == [] do
      %{}
    else
      Groups.list_group_types!(authorize?: false, query: [filter: [id: [in: type_ids]]])
      |> Map.new(&{&1.id, &1.name})
    end
  end

  defp flatten_tree(tree) do
    tree
    |> Enum.flat_map(fn node -> [node | flatten_tree(node.children)] end)
    |> Enum.filter(&(&1.rows != []))
  end

  defp subtree_groups(scope_groups), do: GroupSubtree.groups(scope_groups)

  # --- empty shapes ----------------------------------------------------

  defp empty do
    Map.merge(
      %{
        events: [],
        selected_event: nil,
        period: "6w",
        compliance_week: Date.beginning_of_week(SgAdmin.LocalDate.today()),
        alerts: %{alerts: [], no_data: [], settings: %SgAdmin.Groups.AttendanceAlertSettings{}}
      },
      empty_metrics()
    )
  end

  defp empty_metrics do
    %{
      kpis: %{
        event_attendance: nil,
        event_attendance_delta: nil,
        groups_reported: {0, 0},
        people_in_alert: 0
      },
      compliance: [],
      compliance_meeting_date: nil,
      ranking: [],
      absence_reasons: %{},
      absence_people: %{},
      absences_without_reason: 0
    }
  end

  # Local label helper: unlike `SgAdmin.Groups.EventScope` it prefers the event title
  # and falls back to "Evento".
  defmodule EventScope do
    @moduledoc false
    def label(%{title: title}) when is_binary(title) and title != "", do: title
    def label(%{group: %{name: name}}) when is_binary(name), do: name
    def label(%{organization: %{name: name}}) when is_binary(name), do: name
    def label(_), do: "Evento"
  end
end
