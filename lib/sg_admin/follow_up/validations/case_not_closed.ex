defmodule SgAdmin.FollowUp.Validations.CaseNotClosed do
  @moduledoc "For `CaseCheck.clear`: a closed case's marks are history, not editable."
  use Ash.Resource.Validation

  @impl true
  def atomic(_changeset, _opts, _context), do: {:not_atomic, "reads the case"}

  @impl true
  def validate(changeset, _opts, _context) do
    case Ash.get(SgAdmin.FollowUp.FollowUpCase, changeset.data.follow_up_case_id,
           authorize?: false
         ) do
      {:ok, %{status: :closed}} -> {:error, message: "el caso ya está cerrado"}
      _ -> :ok
    end
  end
end
