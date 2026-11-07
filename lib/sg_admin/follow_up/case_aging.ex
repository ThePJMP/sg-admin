defmodule SgAdmin.FollowUp.CaseAging do
  @moduledoc """
  Which open cases have gone stale (`ETAPA_10.md` §8, 10d). Two independent
  signals, both optional and configured per route/stage:

    * **sin contacto** — `FollowUpTrack.aging_days`: the person has had no
      human contact (anything but the system rows `Activity` autogenerates and
      calls/visits that did not reach them) for that many days, counted from the last contact or, if there is none,
      from when the case opened. Aging at *exactly* `aging_days` days.
    * **plazo de la etapa** — `ConsolidationStage.sla_days`: the case has been
      in its stage for *more than* that many days, counted from the last
      `:stage_change` of the case or, if it never moved, from when it opened.

  Derived on read, never stored, and kept out of `AttendanceAlerts` on
  purpose. `evaluate/2` is the batch form: two queries for any number of cases.

  Each result: `%{idle_days:, stage_days:, aging?:, over_sla?:, aged?:}`.
  `aged?` is true if either signal fires.
  """
  require Ash.Query

  alias SgAdmin.FollowUp.{Activity, FollowUpCase}

  # Rows that don't mean anyone spoke with the person: the ones the system
  # writes itself, and tasks (a plan to reach out, which the stage templates
  # also create on entry — counting them would restart the clock every move).
  @system_kinds [:handoff, :stage_change, :case_opened, :case_closed, :case_update, :task]

  @doc """
  `%{case_id => result}` for `cases`. Options: `:today` (default today) and
  `:last_activity` (a `last_activity_by_profile/1` map, to reuse one already
  loaded).
  """
  def evaluate(cases, opts \\ [])
  def evaluate([], _opts), do: %{}

  def evaluate(cases, opts) do
    today = Keyword.get(opts, :today, SgAdmin.LocalDate.today())
    cases = Ash.load!(cases, [:track, :stage], authorize?: false)

    last_activity =
      Keyword.get_lazy(opts, :last_activity, fn ->
        cases |> Enum.map(& &1.profile_id) |> last_activity_by_profile()
      end)

    stage_entries = last_stage_change_by_case(Enum.map(cases, & &1.id))

    Map.new(cases, fn follow_up ->
      idle_since = latest([last_activity[follow_up.profile_id], follow_up.opened_at])
      in_stage_since = latest([stage_entries[follow_up.id], follow_up.opened_at])

      {follow_up.id,
       result(follow_up, days_since(idle_since, today), days_since(in_stage_since, today))}
    end)
  end

  @doc "Activity kinds that never count as contact with the person (system rows and tasks)."
  def system_kinds, do: @system_kinds

  @doc "`%{profile_id => DateTime}` of each person's most recent human contact."
  def last_activity_by_profile([]), do: %{}

  def last_activity_by_profile(profile_ids) do
    Activity
    |> Ash.Query.filter(
      profile_id in ^profile_ids and kind not in ^@system_kinds and outcome == :reached
    )
    |> Ash.Query.select([:profile_id, :inserted_at])
    |> Ash.read!(authorize?: false)
    |> Enum.group_by(& &1.profile_id, & &1.inserted_at)
    |> Map.new(fn {id, dates} -> {id, Enum.max(dates, DateTime)} end)
  end

  @doc "Whether `follow_up` (with `:track`/`:stage` loaded) has any aging threshold configured."
  def watched?(%FollowUpCase{track: track, stage: stage}),
    do: not is_nil(track.aging_days) or not is_nil(stage && stage.sla_days)

  defp last_stage_change_by_case([]), do: %{}

  defp last_stage_change_by_case(case_ids) do
    Activity
    |> Ash.Query.filter(follow_up_case_id in ^case_ids and kind == :stage_change)
    |> Ash.Query.select([:follow_up_case_id, :inserted_at])
    |> Ash.read!(authorize?: false)
    |> Enum.group_by(& &1.follow_up_case_id, & &1.inserted_at)
    |> Map.new(fn {id, dates} -> {id, Enum.max(dates, DateTime)} end)
  end

  # A case parked in a `:done` / `:lost` stage is finished business: never stale.
  defp result(%{stage: %{kind: kind}}, idle_days, stage_days) when kind in [:done, :lost],
    do: %{
      idle_days: idle_days,
      stage_days: stage_days,
      aging?: false,
      over_sla?: false,
      aged?: false
    }

  defp result(follow_up, idle_days, stage_days) do
    aging? = not is_nil(follow_up.track.aging_days) and idle_days >= follow_up.track.aging_days

    over_sla? =
      not is_nil(follow_up.stage) and not is_nil(follow_up.stage.sla_days) and
        stage_days > follow_up.stage.sla_days

    %{
      idle_days: idle_days,
      stage_days: stage_days,
      aging?: aging?,
      over_sla?: over_sla?,
      aged?: aging? or over_sla?
    }
  end

  defp latest(datetimes) do
    datetimes |> Enum.reject(&is_nil/1) |> Enum.max(DateTime)
  end

  defp days_since(%DateTime{} = at, %Date{} = today),
    do: max(Date.diff(today, SgAdmin.LocalDate.from_utc(at)), 0)
end
