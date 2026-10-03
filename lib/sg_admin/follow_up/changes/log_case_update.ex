defmodule SgAdmin.FollowUp.Changes.LogCaseUpdate do
  @moduledoc """
  Writes an `Activity{kind: :case_update}` after a case transition that has
  no dedicated kind (propose closure, return it, reopen). `:message` is the
  headline; `:note_argument` names an action argument to append.
  """
  use Ash.Resource.Change

  alias SgAdmin.FollowUp.CaseEvents

  @impl true
  def change(changeset, opts, context) do
    Ash.Changeset.after_action(changeset, fn changeset, case ->
      note = opts[:note_argument] && Ash.Changeset.get_argument(changeset, opts[:note_argument])
      body = if note in [nil, ""], do: opts[:message], else: "#{opts[:message]}: #{note}"
      CaseEvents.log_update(case, context.actor, body)
      {:ok, case}
    end)
  end
end
