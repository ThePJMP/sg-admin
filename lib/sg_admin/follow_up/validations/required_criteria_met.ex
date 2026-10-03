defmodule SgAdmin.FollowUp.Validations.RequiredCriteriaMet do
  @moduledoc """
  For `FollowUpCase.propose_closure` (`ETAPA_10.md` §4): every `required?`
  criterion of the track must be met *now* (`CaseCriteria.evaluate/1`
  re-reads from the database). A track with no criteria never blocks.
  Closing by exception deliberately skips this.
  """
  use Ash.Resource.Validation

  alias SgAdmin.FollowUp.CaseCriteria

  @impl true
  def atomic(_changeset, _opts, _context), do: {:not_atomic, "evaluates criteria"}

  @impl true
  def validate(changeset, _opts, _context) do
    case CaseCriteria.missing_required(changeset.data) do
      [] ->
        :ok

      missing ->
        labels = Enum.map_join(missing, ", ", & &1.criterion.label)
        {:error, message: "faltan requisitos para proponer el cierre: #{labels}"}
    end
  end
end
