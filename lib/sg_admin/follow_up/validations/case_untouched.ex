defmodule SgAdmin.FollowUp.Validations.CaseUntouched do
  @moduledoc """
  For `FollowUpCase.undo_capture`: the case must still be open and without an
  owner **in the database**. The record handed to the action may be a stale
  copy (a LiveView list loaded before the coordinator assigned it), so this
  re-reads instead of trusting the changeset's data.
  """
  use Ash.Resource.Validation

  @impl true
  def atomic(_changeset, _opts, _context), do: {:not_atomic, "re-reads the case"}

  @impl true
  def validate(changeset, _opts, _context) do
    case Ash.get(SgAdmin.FollowUp.FollowUpCase, changeset.data.id, authorize?: false) do
      {:ok, %{status: :open, owner_id: nil}} -> :ok
      {:ok, _} -> {:error, message: "el caso ya avanzó o tiene responsable"}
      {:error, _} -> {:error, message: "el caso ya no existe"}
    end
  end
end
