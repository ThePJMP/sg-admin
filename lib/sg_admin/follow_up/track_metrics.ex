defmodule SgAdmin.FollowUp.TrackMetrics do
  @moduledoc """
  The numbers behind a route's metrics screen (`ETAPA_10.md` §8, 10d): where
  its cases come from, how fast they are reached, how long they take and how
  they end. Derived on read, nothing stored.

  Two views of the same route, on purpose:

    * **The cohort** — cases *opened within the period* (any status): totals,
      first contact, cycle, closing rate, origin and outcomes. "How did the
      people who arrived in these months fare?"
    * **Right now** — every case that is open today, whatever its period:
      stages, aging and the list to take up again. A case opened long ago and
      still stuck must not disappear because the period is short.

  Definitions:

    * *Primer contacto* — days from `opened_at` to the first human `Activity`
      on the person at or after it (system rows don't count, as in
      `CaseAging`). It runs from the opening even if nobody owns the case
      yet: that wait is what the coordination wants to see. Cases never
      contacted are left out of the median and the «< 3 días» share.
    * *Ciclo* — `opened_at` to `closed_at`, closed cases only.
    * *Cierre exitoso* — closed cases whose reason has `outcome: :success`,
      over the closed ones.

  Medians, not means, so one straggler doesn't bend the figure.

  **Who sees what:** with `actor:` the case reads go through the case's own
  policy (`ActorCanSeeCase`), so the figures cover exactly the cases that
  person sees on the board — a leader gets their network's, the route's
  coordination and admins get all. Without `actor:` nothing is filtered.
  The catalogues (stages, reasons, events, sources) and the activity lookups
  for cases already visible are not sensitive and read unauthorized.
  """
  require Ash.Query

  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.{Activity, CaseAging, ClosureReason, FollowUpCase}
  alias SgAdmin.Groups.Event

  @fast_contact_days 3
  @outcomes [:success, :lost, :other]
  @aged_list_size 5

  @doc """
  Metrics for `track`. Options: `:actor` (scope to what they may see),
  `:period` (`90`, `180`, `365` days or `:all`, default `:all`), `:by`
  (`:event` or `:source`, how origin is grouped) and `:today`.
  """
  def build(track, opts \\ []) do
    today = Keyword.get(opts, :today, SgAdmin.LocalDate.today())
    period = Keyword.get(opts, :period, :all)
    by = Keyword.get(opts, :by, :event)
    actor = Keyword.get(opts, :actor)

    cohort = cohort(track, period, today, actor)
    closed = Enum.filter(cohort, &(&1.status == :closed))
    reasons = reasons_by_id(track)
    open_now = open_now(track, actor)
    aging = CaseAging.evaluate(open_now, today: today)
    aged = Enum.filter(open_now, &aging[&1.id].aged?)

    %{
      period: period,
      by: by,
      kpis: kpis(cohort, closed, reasons, aged, open_now),
      origin: origin(cohort, by, reasons),
      stages: stages(track, open_now, aging),
      outcomes: outcomes(closed, reasons),
      aged: aged_list(aged, aging),
      aged_count: length(aged)
    }
  end

  # --- cohort ---------------------------------------------------------

  defp cohort(track, period, today, actor) do
    FollowUpCase
    |> Ash.Query.filter(track_id == ^track.id)
    |> since(period, today)
    |> read_cases(actor)
  end

  defp since(query, :all, _today), do: query

  defp since(query, days, today) when is_integer(days) do
    from = DateTime.new!(Date.add(today, -days), ~T[00:00:00])
    Ash.Query.filter(query, opened_at >= ^from)
  end

  defp open_now(track, actor) do
    FollowUpCase
    |> Ash.Query.filter(track_id == ^track.id and status != :closed)
    |> Ash.Query.load([:profile, :owner, :stage])
    |> read_cases(actor)
  end

  defp read_cases(query, nil), do: Ash.read!(query, authorize?: false)
  defp read_cases(query, actor), do: Ash.read!(query, actor: actor)

  defp reasons_by_id(track) do
    ClosureReason
    |> Ash.Query.for_read(:all_including_archived)
    |> Ash.Query.filter(track_id == ^track.id)
    |> Ash.read!(authorize?: false)
    |> Map.new(&{&1.id, &1})
  end

  # --- indicators -----------------------------------------------------

  defp kpis(cohort, closed, reasons, aged, open_now) do
    success = Enum.count(closed, &(outcome(&1, reasons) == :success))
    first_contact = first_contact_days(cohort)

    %{
      cases: length(cohort),
      still_open: Enum.count(cohort, &(&1.status != :closed)),
      contacted: length(first_contact),
      first_contact_median: median(first_contact),
      first_contact_fast_pct:
        pct(Enum.count(first_contact, &(&1 < @fast_contact_days)), length(first_contact)),
      closed: length(closed),
      cycle_median_days: closed |> Enum.map(&cycle_days/1) |> median() |> round_or_nil(),
      success: success,
      success_rate: pct(success, length(closed)),
      aged: length(aged),
      open_now: length(open_now)
    }
  end

  defp first_contact_days([]), do: []

  defp first_contact_days(cohort) do
    contacts =
      Activity
      |> Ash.Query.filter(
        profile_id in ^Enum.map(cohort, & &1.profile_id) and
          kind not in ^CaseAging.system_kinds()
      )
      |> Ash.Query.select([:profile_id, :inserted_at])
      |> Ash.read!(authorize?: false)
      |> Enum.group_by(& &1.profile_id, & &1.inserted_at)

    for follow_up <- cohort,
        first = first_after(contacts[follow_up.profile_id], follow_up.opened_at),
        do: days_between(follow_up.opened_at, first)
  end

  defp first_after(nil, _opened_at), do: nil

  defp first_after(times, opened_at) do
    times
    |> Enum.filter(&(DateTime.compare(&1, opened_at) != :lt))
    |> Enum.min(DateTime, fn -> nil end)
  end

  defp cycle_days(follow_up), do: days_between(follow_up.opened_at, follow_up.closed_at)

  # --- origin ---------------------------------------------------------

  defp origin(cohort, by, reasons) do
    names = origin_names(cohort, by)

    cohort
    |> Enum.group_by(&origin_key(&1, by))
    |> Enum.map(fn {key, cases} ->
      closed = Enum.filter(cases, &(&1.status == :closed))
      success = Enum.count(closed, &(outcome(&1, reasons) == :success))

      %{
        key: key,
        name: Map.get(names, key, unknown_origin(by)),
        cases: length(cases),
        closed: length(closed),
        success_rate: pct(success, length(closed)),
        cycle_median_days: closed |> Enum.map(&cycle_days/1) |> median() |> round_or_nil()
      }
    end)
    |> Enum.sort_by(&{is_nil(&1.key), -&1.cases, &1.name})
  end

  defp origin_key(follow_up, :event), do: follow_up.source_event_id
  defp origin_key(follow_up, :source), do: follow_up.source_id

  defp unknown_origin(:event), do: "Sin evento de origen"
  defp unknown_origin(:source), do: "Sin fuente"

  defp origin_names(cohort, :event) do
    ids = cohort |> Enum.map(& &1.source_event_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    Event
    |> Ash.Query.for_read(:all_including_archived)
    |> Ash.Query.filter(id in ^ids)
    |> Ash.read!(authorize?: false)
    |> Map.new(&{&1.id, &1.title || "Evento sin título"})
  end

  defp origin_names(cohort, :source) do
    ids = cohort |> Enum.map(& &1.source_id) |> Enum.reject(&is_nil/1) |> Enum.uniq()

    SgAdmin.FollowUp.CaseSource
    |> Ash.Query.for_read(:all_including_archived)
    |> Ash.Query.filter(id in ^ids)
    |> Ash.read!(authorize?: false)
    |> Map.new(&{&1.id, &1.name})
  end

  # --- right now ------------------------------------------------------

  defp stages(track, open_now, aging) do
    by_stage = Enum.group_by(open_now, & &1.stage_id)

    FollowUp.list_all_consolidation_stages!(authorize?: false)
    |> Enum.filter(&(&1.track_id == track.id))
    |> Enum.sort_by(&{&1.position, &1.inserted_at})
    |> Enum.map(fn stage ->
      cases = Map.get(by_stage, stage.id, [])

      %{
        stage: stage,
        count: length(cases),
        avg_days: cases |> Enum.map(&aging[&1.id].stage_days) |> mean(),
        aged: Enum.count(cases, &aging[&1.id].aged?)
      }
    end)
    |> Enum.reject(&(not is_nil(&1.stage.archived_at) and &1.count == 0))
  end

  defp aged_list(aged, aging) do
    aged
    |> Enum.map(&Map.put(aging[&1.id], :follow_up, &1))
    |> Enum.sort_by(&{-&1.idle_days, &1.follow_up.profile.name})
    |> Enum.take(@aged_list_size)
  end

  # --- outcomes -------------------------------------------------------

  defp outcomes(closed, reasons) do
    by_outcome = Enum.group_by(closed, &outcome(&1, reasons))

    for outcome <- @outcomes do
      cases = Map.get(by_outcome, outcome, [])

      %{
        outcome: outcome,
        total: length(cases),
        reasons:
          cases
          |> Enum.frequencies_by(&reason_name(&1, reasons))
          |> Enum.map(fn {name, count} -> %{name: name, count: count} end)
          |> Enum.sort_by(&{-&1.count, &1.name})
      }
    end
  end

  defp outcome(%{closure_reason_id: id}, reasons) do
    case Map.fetch(reasons, id) do
      {:ok, reason} -> reason.outcome
      :error -> :other
    end
  end

  defp reason_name(%{closure_reason_id: id}, reasons) do
    case Map.fetch(reasons, id) do
      {:ok, reason} -> reason.name
      :error -> "Sin motivo"
    end
  end

  # --- numbers --------------------------------------------------------

  defp days_between(from, to), do: DateTime.diff(to, from, :second) / 86_400

  defp pct(_part, 0), do: nil
  defp pct(part, whole), do: round(part / whole * 100)

  defp mean([]), do: nil
  defp mean(values), do: Float.round(Enum.sum(values) / length(values), 1)

  defp median([]), do: nil

  defp median(values) do
    sorted = Enum.sort(values)
    count = length(sorted)
    middle = div(count, 2)

    if rem(count, 2) == 1,
      do: Enum.at(sorted, middle),
      else: (Enum.at(sorted, middle - 1) + Enum.at(sorted, middle)) / 2
  end

  defp round_or_nil(nil), do: nil
  defp round_or_nil(value), do: round(value)
end
