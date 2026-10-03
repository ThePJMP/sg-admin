defmodule SgAdmin.FollowUp.Validations.CheckableCriterion do
  @moduledoc """
  For `CaseCheck.mark`: the criterion must be a manual one of the case's own
  track, the case must still be open, and a `:manual_count` needs a value
  (it can't exceed the target by accident of a typo: capped at 10× target is
  not enforced — leaders legitimately overshoot — only `>= 0`).
  """
  use Ash.Resource.Validation

  @impl true
  def atomic(_changeset, _opts, _context), do: {:not_atomic, "reads the case and criterion"}

  @impl true
  def validate(changeset, _opts, _context) do
    case_id = Ash.Changeset.get_attribute(changeset, :follow_up_case_id)
    criterion_id = Ash.Changeset.get_attribute(changeset, :criterion_id)
    value = Ash.Changeset.get_attribute(changeset, :value)

    with {:ok, follow_up} <- Ash.get(SgAdmin.FollowUp.FollowUpCase, case_id, authorize?: false),
         {:ok, criterion} <-
           Ash.get(SgAdmin.FollowUp.ClosureCriterion, criterion_id, authorize?: false) do
      cond do
        follow_up.status == :closed ->
          {:error, field: :follow_up_case_id, message: "el caso ya está cerrado"}

        criterion.track_id != follow_up.track_id ->
          {:error, field: :criterion_id, message: "el criterio no pertenece a la ruta del caso"}

        criterion.kind == :manual_check ->
          :ok

        criterion.kind == :manual_count and is_integer(value) ->
          :ok

        criterion.kind == :manual_count ->
          {:error, field: :value, message: "indica cuánto llevas"}

        true ->
          {:error,
           field: :criterion_id, message: "ese criterio se evalúa solo, no se marca a mano"}
      end
    else
      _ -> {:error, field: :criterion_id, message: "caso o criterio no encontrado"}
    end
  end
end
