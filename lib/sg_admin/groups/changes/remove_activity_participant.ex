defmodule SgAdmin.Groups.Changes.RemoveActivityParticipant do
  @moduledoc """
  Backs `Activity.remove_participant`
  (`design_handoff_seguimiento_pastoral/README.md` Parte 1). Idempotent: a
  no-op if the profile wasn't a participant.
  """
  use Ash.Resource.Change

  alias SgAdmin.Groups.ActivityParticipant

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, activity ->
      require Ash.Query
      profile_id = Ash.Changeset.get_argument(changeset, :profile_id)

      ActivityParticipant
      |> Ash.Query.filter(activity_id == ^activity.id and profile_id == ^profile_id)
      |> Ash.read!(authorize?: false)
      |> Enum.each(&Ash.destroy!(&1, authorize?: false))

      {:ok, activity}
    end)
  end
end
