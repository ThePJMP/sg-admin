defmodule SgAdmin.FollowUp.CaseCriteria do
  @moduledoc """
  Evaluates a track's `ClosureCriterion`s against a `FollowUpCase`
  (`ETAPA_10.md` §3.3). Read-only and derived on purpose: the automatic
  kinds are never persisted (a stored copy would drift from the attendance
  and activity it came from); only manual marks live in `CaseCheck`, and
  the result at the moment of closing is frozen in `closure_snapshot`.

  Each result is `%{criterion:, met?:, current:, target:}` (`target` is 1 for
  yes/no criteria). Reads run with `authorize?: false` — the caller already
  decided the actor may see the case.

  `evaluate_many/1` is the batch form for the board: one query per
  criterion kind for all the cases, not one per case.
  """
  require Ash.Query

  alias SgAdmin.Groups.{Attendance, Event, Membership}
  alias SgAdmin.FollowUp.{Activity, ClosureCriterion, FollowUpCase}
  alias SgAdmin.FollowUp.CaseCheck

  @doc "Results for one case (a struct or an id)."
  def evaluate(%FollowUpCase{} = follow_up) do
    follow_up |> List.wrap() |> evaluate_many() |> Map.get(follow_up.id, [])
  end

  def evaluate(case_id) when is_binary(case_id) do
    case_id |> then(&Ash.get!(FollowUpCase, &1, authorize?: false)) |> evaluate()
  end

  @doc "`%{case_id => [result]}` for a list of cases."
  def evaluate_many([]), do: %{}

  def evaluate_many(cases) do
    criteria_by_track = criteria_by_track(cases)
    checks = checks_by_case(cases)
    ctx = %{today: SgAdmin.LocalDate.today(), presence_event_ids: presence_event_ids()}

    all = criteria_by_track |> Map.values() |> List.flatten()
    facts = Map.new(all, &{&1.id, facts(&1, cases, ctx)})

    Map.new(cases, fn follow_up ->
      results =
        criteria_by_track
        |> Map.get(follow_up.track_id, [])
        |> Enum.map(fn criterion ->
          result(
            criterion,
            follow_up,
            facts[criterion.id],
            checks[{follow_up.id, criterion.id}],
            ctx
          )
        end)

      {follow_up.id, results}
    end)
  end

  @doc "Required criteria not met yet."
  def missing_required(%FollowUpCase{} = follow_up) do
    follow_up |> evaluate() |> Enum.filter(&(&1.criterion.required? and not &1.met?))
  end

  @doc "`{met, total}` over the required criteria — for the board chip."
  def required_progress(results) do
    required = Enum.filter(results, & &1.criterion.required?)
    {Enum.count(required, & &1.met?), length(required)}
  end

  @doc "A plain-map copy of the results, safe to store in `closure_snapshot`."
  def snapshot(results) do
    Enum.map(results, fn r ->
      %{
        "id" => r.criterion.id,
        "label" => r.criterion.label,
        "kind" => Atom.to_string(r.criterion.kind),
        "required" => r.criterion.required?,
        "met" => r.met?,
        "current" => r.current,
        "target" => r.target
      }
    end)
  end

  # --- loading ---------------------------------------------------------

  defp criteria_by_track(cases) do
    track_ids = cases |> Enum.map(& &1.track_id) |> Enum.uniq()

    ClosureCriterion
    |> Ash.Query.filter(track_id in ^track_ids)
    |> Ash.Query.sort(position: :asc, inserted_at: :asc)
    |> Ash.read!(authorize?: false)
    |> Enum.group_by(& &1.track_id)
  end

  defp checks_by_case(cases) do
    ids = Enum.map(cases, & &1.id)

    CaseCheck
    |> Ash.Query.filter(follow_up_case_id in ^ids)
    |> Ash.read!(authorize?: false)
    |> Map.new(&{{&1.follow_up_case_id, &1.criterion_id}, &1})
  end

  defp presence_event_ids do
    Event
    |> Ash.Query.filter(defines_presence? == true)
    |> Ash.Query.select([:id])
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.id)
  end

  # --- per-kind facts, one query per criterion for all cases -------------

  defp facts(%{kind: :attendance} = criterion, cases, ctx) do
    event_ids = criterion.params["event_ids"] || ctx.presence_event_ids
    profile_ids = profile_ids(cases)

    if event_ids == [] do
      []
    else
      Attendance
      |> Ash.Query.filter(
        profile_id in ^profile_ids and status == :present and
          exists(meeting, event_id in ^event_ids)
      )
      |> Ash.Query.load(:meeting)
      |> Ash.read!(authorize?: false)
      |> Enum.uniq_by(&{&1.profile_id, &1.meeting_id})
    end
  end

  defp facts(%{kind: :membership} = criterion, cases, _ctx) do
    type_id = criterion.params["group_type_id"]
    kinds = if criterion.params["include_guests?"], do: [:member, :guest], else: [:member]

    Membership
    |> Ash.Query.filter(
      profile_id in ^profile_ids(cases) and active == true and approval_status == :approved and
        kind in ^kinds and exists(group, group_type_id == ^type_id)
    )
    |> Ash.read!(authorize?: false)
  end

  defp facts(%{kind: :activity_count} = criterion, cases, _ctx) do
    kinds = Enum.map(criterion.params["kinds"] || [], &String.to_existing_atom/1)

    Activity
    |> Ash.Query.filter(
      profile_id in ^profile_ids(cases) and kind in ^kinds and status == :done and
        outcome == :reached
    )
    |> Ash.Query.select([:profile_id, :occurred_on])
    |> Ash.read!(authorize?: false)
  end

  defp facts(_criterion, _cases, _ctx), do: nil

  defp profile_ids(cases), do: cases |> Enum.map(& &1.profile_id) |> Enum.uniq()

  # --- per-kind result ---------------------------------------------------

  defp result(%{kind: :attendance} = c, follow_up, rows, _check, ctx) do
    since = Date.beginning_of_week(SgAdmin.LocalDate.from_utc(follow_up.opened_at))
    floor = weeks_floor(c.params["weeks"], ctx.today)

    count =
      Enum.count(rows, fn a ->
        a.profile_id == follow_up.profile_id and Date.compare(a.meeting.week_date, since) != :lt and
          Date.compare(a.meeting.week_date, floor) != :lt
      end)

    counting(c, count, c.params["count"])
  end

  defp result(%{kind: :membership} = c, follow_up, rows, _check, _ctx) do
    met? = Enum.any?(rows, &(&1.profile_id == follow_up.profile_id))
    build(c, met?, if(met?, do: 1, else: 0), 1)
  end

  defp result(%{kind: :activity_count} = c, follow_up, rows, _check, _ctx) do
    opened_on = SgAdmin.LocalDate.from_utc(follow_up.opened_at)

    count =
      Enum.count(rows, fn a ->
        a.profile_id == follow_up.profile_id and Date.compare(a.occurred_on, opened_on) != :lt
      end)

    counting(c, count, c.params["count"])
  end

  defp result(%{kind: :time_elapsed} = c, follow_up, _facts, _check, ctx) do
    days = Date.diff(ctx.today, SgAdmin.LocalDate.from_utc(follow_up.opened_at))
    counting(c, max(days, 0), c.params["days"])
  end

  defp result(%{kind: :manual_check} = c, _follow_up, _facts, check, _ctx) do
    met? = not is_nil(check)
    build(c, met?, if(met?, do: 1, else: 0), 1)
  end

  defp result(%{kind: :manual_count} = c, _follow_up, _facts, check, _ctx) do
    counting(c, (check && check.value) || 0, c.params["target"])
  end

  defp counting(criterion, current, target) do
    build(criterion, current >= target, min(current, target), target)
  end

  defp build(criterion, met?, current, target) do
    %{criterion: criterion, met?: met?, current: current, target: target}
  end

  defp weeks_floor(nil, _today), do: ~D[1970-01-01]
  defp weeks_floor(weeks, today), do: Date.add(today, -7 * weeks)
end
