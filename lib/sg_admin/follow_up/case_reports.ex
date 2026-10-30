defmodule SgAdmin.FollowUp.CaseReports do
  @moduledoc """
  Who owes a report this week (`ETAPA_10.md` §12, 10d).

  A report is due when the case is open, its track asks for reports
  (`FollowUpTrack.report_weekday`), its stage doesn't exempt it
  (`ConsolidationStage.requires_report?` — e.g. once classes start a progress
  update is enough) and the case's owner hasn't submitted one for the
  current ISO week. It falls due *on* the track's weekday: before it, the
  case is not pending yet.

  Reads run with `authorize?: false`: callers scope by `:owner_id` /
  `:track_id` and decide what the actor may see.
  """
  require Ash.Query

  alias SgAdmin.FollowUp.{CaseReport, FollowUpCase}

  @doc "The Monday of `date`'s ISO week — the `period_start` of a report."
  def period_start(%Date{} = date), do: Date.beginning_of_week(date, :monday)

  @doc "The day the report for the week of `date` falls due, for a track's weekday (1 = Monday)."
  def due_on(%Date{} = date, weekday) when weekday in 1..7,
    do: date |> period_start() |> Date.add(weekday - 1)

  @doc """
  Open cases that owe a report now and haven't delivered it, oldest first.
  Options: `:owner_id`, `:track_id`, `:today` (default today).
  """
  def pending(opts \\ []) do
    today = Keyword.get(opts, :today, SgAdmin.LocalDate.today())
    period = period_start(today)

    reported_ids =
      CaseReport
      |> Ash.Query.filter(period_start == ^period)
      |> Ash.Query.select([:follow_up_case_id])
      |> Ash.read!(authorize?: false)
      |> MapSet.new(& &1.follow_up_case_id)

    FollowUpCase
    |> Ash.Query.filter(
      status != :closed and not is_nil(track.report_weekday) and
        (is_nil(stage_id) or stage.requires_report? == true)
    )
    |> filter_by(:owner_id, opts[:owner_id])
    |> filter_by(:track_id, opts[:track_id])
    |> Ash.Query.sort(opened_at: :asc)
    |> Ash.Query.load([:track, :profile, :owner, :stage])
    |> Ash.read!(authorize?: false)
    |> Enum.filter(&(due?(&1, today) and not MapSet.member?(reported_ids, &1.id)))
  end

  @doc "Whether `follow_up` (with `:track` loaded) is past its report day this week."
  def due?(%{track: %{report_weekday: weekday}}, %Date{} = today) when weekday in 1..7,
    do: Date.compare(today, due_on(today, weekday)) != :lt

  def due?(_follow_up, _today), do: false

  @doc "The report of `follow_up_id` for the current week, if delivered."
  def current(follow_up_id, today \\ SgAdmin.LocalDate.today()) do
    period = period_start(today)

    CaseReport
    |> Ash.Query.filter(follow_up_case_id == ^follow_up_id and period_start == ^period)
    |> Ash.read_one!(authorize?: false)
  end

  defp filter_by(query, _field, nil), do: query
  defp filter_by(query, :owner_id, id), do: Ash.Query.filter(query, owner_id == ^id)
  defp filter_by(query, :track_id, id), do: Ash.Query.filter(query, track_id == ^id)
end
