defmodule SgAdmin.Accounts.Validations.MergeableProfiles do
  @moduledoc """
  Guards `SgAdmin.Accounts.Profile.merge_into` (`design_handoff_admin` §6,
  PLAN.md Etapa 11). The merge only handles the **simple case**: neither
  ficha has a linked `User`. When both (or either) carry a credential,
  deciding which one survives is a step that isn't designed yet (§4) — so
  the action is blocked with a clear message rather than guessing.
  """
  use Ash.Resource.Validation

  alias SgAdmin.Accounts.Profile

  @impl true
  def validate(changeset, _opts, _context) do
    target_id = Ash.Changeset.get_argument(changeset, :target_id)
    source = changeset.data

    cond do
      source.id == target_id ->
        {:error, field: :target_id, message: "no se puede fusionar una ficha consigo misma"}

      not is_nil(source.user_id) ->
        {:error,
         field: :target_id,
         message:
           "esta ficha tiene un usuario vinculado; resolver la credencial no está diseñado aún"}

      true ->
        check_target(target_id)
    end
  end

  defp check_target(target_id) do
    case Ash.get(Profile, target_id, authorize?: false, action: :all_including_archived) do
      {:ok, %{user_id: nil}} ->
        :ok

      {:ok, _} ->
        {:error, field: :target_id, message: "la ficha de destino tiene un usuario vinculado"}

      _ ->
        {:error, field: :target_id, message: "la ficha de destino no existe"}
    end
  end
end
