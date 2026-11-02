defmodule SgAdmin.FollowUp.Validations.CaseMatchesProfile do
  @moduledoc """
  A contact logged *from* a case (`follow_up_case_id`) must belong to that
  case's person and the case must still be open. The id comes from whoever
  renders the form, so it is checked here instead of trusted.
  """
  use Ash.Resource.Validation

  alias SgAdmin.FollowUp.FollowUpCase

  @impl true
  def atomic(_changeset, _opts, _context), do: :ok

  @impl true
  def validate(changeset, _opts, _context) do
    case Ash.Changeset.get_attribute(changeset, :follow_up_case_id) do
      nil -> :ok
      case_id -> check(case_id, Ash.Changeset.get_attribute(changeset, :profile_id))
    end
  end

  defp check(case_id, profile_id) do
    case Ash.get(FollowUpCase, case_id, authorize?: false) do
      {:ok, %{profile_id: ^profile_id, status: status}} when status != :closed -> :ok
      _ -> {:error, field: :follow_up_case_id, message: "no es un caso abierto de esa persona"}
    end
  end
end
