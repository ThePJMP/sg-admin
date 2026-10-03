defmodule SgAdmin.FollowUp.Validations.SourceInTrack do
  @moduledoc "For `FollowUpCase.open_case`: `source_id`, when set, must be a source of the case's own track."
  use Ash.Resource.Validation

  @impl true
  def atomic(_changeset, _opts, _context), do: {:not_atomic, "reads the source"}

  @impl true
  def validate(changeset, _opts, _context) do
    source_id = Ash.Changeset.get_attribute(changeset, :source_id)
    track_id = Ash.Changeset.get_attribute(changeset, :track_id)

    case source_id && Ash.get(SgAdmin.FollowUp.CaseSource, source_id, authorize?: false) do
      nil -> :ok
      {:ok, %{track_id: ^track_id}} -> :ok
      _ -> {:error, field: :source_id, message: "la fuente no pertenece a la ruta"}
    end
  end
end
