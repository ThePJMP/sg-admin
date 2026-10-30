defmodule SgAdmin.FollowUp.Validations.CaseAcceptsReport do
  @moduledoc """
  For `CaseReport.submit`: the case must be open and its track must ask for
  reports (`report_weekday` set) — a report on a closed case, or on a track
  that doesn't use them, is a mistake rather than data.
  """
  use Ash.Resource.Validation

  alias SgAdmin.FollowUp.FollowUpCase

  @impl true
  def atomic(_changeset, _opts, _context), do: {:not_atomic, "reads the case"}

  @impl true
  def validate(changeset, _opts, _context) do
    case_id = Ash.Changeset.get_attribute(changeset, :follow_up_case_id)

    case Ash.get(FollowUpCase, case_id, load: [:track], authorize?: false) do
      {:ok, %{status: :closed}} ->
        {:error, field: :follow_up_case_id, message: "el caso ya está cerrado"}

      {:ok, %{track: %{report_weekday: nil}}} ->
        {:error, field: :follow_up_case_id, message: "la ruta no pide reportes"}

      {:ok, _} ->
        :ok

      _ ->
        {:error, field: :follow_up_case_id, message: "caso no encontrado"}
    end
  end
end
