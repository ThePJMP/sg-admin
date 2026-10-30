defmodule SgAdmin.FollowUp.Changes.StampCaseClosure do
  @moduledoc """
  Backs `approve_closure`/`close_by_exception`: closes the case, stamps who
  and when, keeps a `closure_snapshot` of what was demanded (criteria arrive
  — `CaseCriteria.snapshot/1` — plus whether it was an exception) and writes the
  `Activity{kind: :case_closed}`.
  """
  use Ash.Resource.Change

  alias SgAdmin.FollowUp.CaseEvents

  @impl true
  def change(changeset, opts, context) do
    exception? = Keyword.fetch!(opts, :exception?)

    changeset
    |> Ash.Changeset.force_change_attribute(:status, :closed)
    |> Ash.Changeset.force_change_attribute(:closed_at, DateTime.utc_now())
    |> Ash.Changeset.force_change_attribute(:closure_snapshot, %{
      "exception" => exception?,
      "criteria" =>
        SgAdmin.FollowUp.CaseCriteria.snapshot(
          SgAdmin.FollowUp.CaseCriteria.evaluate(changeset.data)
        )
    })
    |> SgAdmin.FollowUp.Changes.StampCaseActor.change([field: :closed_by_id], context)
    |> Ash.Changeset.after_action(fn _changeset, case ->
      reason =
        Ash.get!(SgAdmin.FollowUp.ClosureReason, case.closure_reason_id,
          action: :all_including_archived,
          authorize?: false
        )

      suffix = if exception?, do: " (por excepción)", else: ""
      CaseEvents.log_closed(case, context.actor, "Caso cerrado: #{reason.name}#{suffix}")
      SgAdmin.FollowUp.StageTasks.cancel_pending(case)
      {:ok, case}
    end)
  end
end
