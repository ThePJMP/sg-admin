defmodule SgAdmin.FollowUp.Validations.ReasonInTrack do
  @moduledoc "For the closing actions of `FollowUpCase`: the reason must be an active one of the case's own track."
  use Ash.Resource.Validation

  @impl true
  def atomic(_changeset, _opts, _context), do: {:not_atomic, "reads the reason"}

  @impl true
  def validate(changeset, _opts, _context) do
    reason_id = Ash.Changeset.get_attribute(changeset, :closure_reason_id)
    track_id = Ash.Changeset.get_data(changeset, :track_id)

    case reason_id && Ash.get(SgAdmin.FollowUp.ClosureReason, reason_id, authorize?: false) do
      nil ->
        :ok

      {:ok, %{track_id: ^track_id}} ->
        :ok

      _ ->
        {:error, field: :closure_reason_id, message: "el motivo no pertenece a la ruta del caso"}
    end
  end
end
