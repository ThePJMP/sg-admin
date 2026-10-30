defmodule SgAdmin.FollowUp.Changes.StampCaseReport do
  @moduledoc """
  For `CaseReport.submit`: sets `period_start` (the Monday of this week),
  `submitted_at` and the `snapshot` of the case's criteria right now.
  """
  use Ash.Resource.Change

  alias SgAdmin.FollowUp.{CaseCriteria, CaseReports}

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      case_id = Ash.Changeset.get_attribute(changeset, :follow_up_case_id)
      snapshot = case_id |> CaseCriteria.evaluate() |> CaseCriteria.snapshot()

      changeset
      |> Ash.Changeset.force_change_attribute(
        :period_start,
        CaseReports.period_start(SgAdmin.LocalDate.today())
      )
      |> Ash.Changeset.force_change_attribute(:submitted_at, DateTime.utc_now())
      |> Ash.Changeset.force_change_attribute(:snapshot, %{"criteria" => snapshot})
    end)
  end
end
