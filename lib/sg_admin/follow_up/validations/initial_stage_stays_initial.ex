defmodule SgAdmin.FollowUp.Validations.InitialStageStaysInitial do
  @moduledoc """
  The `:initial` stage can't be switched to another kind directly: the track
  would have no entry point. To change it, mark a different stage as initial.
  """
  use Ash.Resource.Validation

  @impl true
  def validate(changeset, _opts, _context) do
    kind = Ash.Changeset.get_attribute(changeset, :kind)

    if changeset.data.kind == :initial and kind != :initial do
      {:error, field: :kind, message: "marca otra etapa como inicial primero"}
    else
      :ok
    end
  end

  @impl true
  def atomic(_changeset, _opts, _context), do: {:not_atomic, "needs the stored kind of the row"}
end
