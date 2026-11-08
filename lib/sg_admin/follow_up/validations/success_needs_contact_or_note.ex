defmodule SgAdmin.FollowUp.Validations.SuccessNeedsContactOrNote do
  @moduledoc """
  For `FollowUpCase.approve_closure`: closing with a `:success` reason must be
  backed by something — a reached human contact since the case opened, or a
  note saying why. Otherwise the route's success rate counts cases nobody
  ever touched.
  """
  use Ash.Resource.Validation

  require Ash.Query

  alias SgAdmin.FollowUp.{Activity, CaseAging, ClosureReason}

  @impl true
  def atomic(_changeset, _opts, _context), do: {:not_atomic, "reads activities"}

  @impl true
  def validate(changeset, _opts, _context) do
    reason_id = Ash.Changeset.get_attribute(changeset, :closure_reason_id)
    note = Ash.Changeset.get_attribute(changeset, :closure_note)

    with true <- not is_nil(reason_id),
         %{outcome: :success} <-
           Ash.get!(ClosureReason, reason_id,
             action: :all_including_archived,
             authorize?: false
           ),
         true <- blank?(note),
         false <- reached_since_opened?(changeset.data) do
      {:error,
       field: :closure_note,
       message:
         "no hay un contacto registrado con la persona: explica en la nota por qué se integró"}
    else
      _ -> :ok
    end
  end

  defp blank?(note), do: is_nil(note) or String.trim(note) == ""

  defp reached_since_opened?(follow_up) do
    system_kinds = CaseAging.system_kinds()

    Activity
    |> Ash.Query.filter(
      profile_id == ^follow_up.profile_id and kind not in ^system_kinds and
        outcome == :reached and inserted_at >= ^follow_up.opened_at
    )
    |> Ash.exists?(authorize?: false)
  end
end
