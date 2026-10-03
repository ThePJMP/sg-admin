defmodule SgAdmin.Accounts.Validations.NoOpenFollowUpCase do
  @moduledoc """
  For `Profile.assign_follow_up_owner` (`ETAPA_10.md` §2): mientras la
  persona tiene un caso abierto, el responsable vive en el caso y se
  reasigna ahí (`FollowUpCase.assign_owner`) — escribirlo en el perfil lo
  desfasaría del caso.
  """
  use Ash.Resource.Validation
  require Ash.Query

  @impl true
  def atomic(_changeset, _opts, _context), do: {:not_atomic, "reads follow-up cases"}

  @impl true
  def validate(changeset, _opts, _context) do
    profile_id = Ash.Changeset.get_data(changeset, :id)

    open? =
      SgAdmin.FollowUp.FollowUpCase
      |> Ash.Query.filter(profile_id == ^profile_id and status != :closed)
      |> Ash.exists?(authorize?: false)

    if open? do
      {:error,
       field: :follow_up_owner_id,
       message: "la persona tiene un caso de seguimiento abierto; reasígnalo desde el caso"}
    else
      :ok
    end
  end
end
