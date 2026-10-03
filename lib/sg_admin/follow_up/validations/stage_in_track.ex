defmodule SgAdmin.FollowUp.Validations.StageInTrack do
  @moduledoc "For `FollowUpCase.set_stage`: the stage must be an active one of the case's own track."
  use Ash.Resource.Validation

  @impl true
  def atomic(_changeset, _opts, _context), do: {:not_atomic, "reads the stage"}

  @impl true
  def validate(changeset, _opts, _context) do
    stage_id = Ash.Changeset.get_attribute(changeset, :stage_id)
    track_id = Ash.Changeset.get_data(changeset, :track_id)

    case Ash.get(SgAdmin.FollowUp.ConsolidationStage, stage_id, authorize?: false) do
      {:ok, %{track_id: ^track_id}} -> :ok
      _ -> {:error, field: :stage_id, message: "la etapa no pertenece a la ruta del caso"}
    end
  end
end
