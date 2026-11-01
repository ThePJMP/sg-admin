defmodule SgAdmin.FollowUp.Validations.StageNotInitial do
  @moduledoc "The `:initial` stage can't be archived: new cases would have nowhere to land."
  use Ash.Resource.Validation

  @impl true
  def validate(changeset, _opts, _context) do
    if changeset.data.kind == :initial do
      {:error, message: "es la etapa inicial: marca otra como inicial antes de archivarla"}
    else
      :ok
    end
  end

  @impl true
  def atomic(_changeset, _opts, _context), do: {:not_atomic, "needs the stored kind of the row"}
end
