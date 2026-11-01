defmodule SgAdmin.FollowUp.CaseExit do
  @moduledoc """
  Moving a case into an exit stage (`:done` / `:lost`) is how a case ends, so it
  goes through the existing closure flow instead of just changing the stage:

    * `:done` — a coordinator of the case proposes the closure (the route's
      required criteria must be met) and approves it with a reason; anyone else
      who may work the case only proposes it, and the coordination approves.
    * `:lost` — a coordinator closes by exception (reason and note required, the
      criteria don't apply to a case that was lost); anyone else can't, and
      gets an error.

  Stage change and closure happen in one transaction: if the closure is refused
  (criteria missing, no reason) the case stays where it was.
  """
  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.{FollowUpCase, TeamScope}

  @exit_kinds [:done, :lost]

  def exit_kind?(kind), do: kind in @exit_kinds

  @doc """
  `attrs` takes `:closure_reason_id` and `:closure_note`. Returns
  `{:ok, case}` or `{:error, error}`.
  """
  def move(%FollowUpCase{} = follow_up, %{kind: kind} = stage, attrs, actor)
      when kind in @exit_kinds do
    Ash.transaction(FollowUpCase, fn ->
      with {:ok, staged} <-
             FollowUp.set_case_stage(follow_up, %{stage_id: stage.id}, actor: actor),
           {:ok, closing} <- close(staged, kind, attrs, actor) do
        closing
      else
        {:error, error} -> Ash.DataLayer.rollback(FollowUpCase, error)
      end
    end)
  end

  defp close(follow_up, kind, attrs, actor) do
    reason = Map.take(attrs, [:closure_reason_id, :closure_note])

    case {coordinator?(follow_up, actor), kind} do
      {true, :lost} ->
        FollowUp.close_case_by_exception(follow_up, reason, actor: actor)

      {true, :done} ->
        with {:ok, proposed} <- FollowUp.propose_case_closure(follow_up, %{}, actor: actor) do
          FollowUp.approve_case_closure(proposed, reason, actor: actor)
        end

      {false, :done} ->
        FollowUp.propose_case_closure(follow_up, %{}, actor: actor)

      {false, :lost} ->
        {:error, "solo la coordinación puede dar un caso por perdido"}
    end
  end

  defp coordinator?(_follow_up, %{admin: true}), do: true

  defp coordinator?(follow_up, actor) do
    TeamScope.covers?(
      ActorProfile.id(actor),
      follow_up.track_id,
      follow_up.profile_id,
      [:coordinator]
    )
  end
end
