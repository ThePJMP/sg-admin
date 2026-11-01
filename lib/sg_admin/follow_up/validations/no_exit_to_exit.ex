defmodule SgAdmin.FollowUp.Validations.NoExitToExit do
  @moduledoc """
  For `FollowUpCase.set_stage`: a case in an exit stage (`:done` / `:lost`) can't
  jump straight to another exit stage — «Resuelto» → «Perdido» says nothing
  true. It goes back to a working stage first.
  """
  use Ash.Resource.Validation

  alias SgAdmin.FollowUp.ConsolidationStage

  @exit_kinds [:done, :lost]

  @impl true
  def atomic(_changeset, _opts, _context), do: {:not_atomic, "reads both stages"}

  @impl true
  def validate(changeset, _opts, _context) do
    from = Ash.Changeset.get_data(changeset, :stage_id)
    to = Ash.Changeset.get_attribute(changeset, :stage_id)

    if from != to and kind(from) in @exit_kinds and kind(to) in @exit_kinds do
      {:error,
       field: :stage_id,
       message:
         "una etapa de salida no pasa directo a otra: regresa el caso a una etapa de trabajo primero"}
    else
      :ok
    end
  end

  defp kind(nil), do: nil

  defp kind(stage_id) do
    case Ash.get(ConsolidationStage, stage_id, authorize?: false) do
      {:ok, stage} -> stage.kind
      _ -> nil
    end
  end
end
