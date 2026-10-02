defmodule SgAdmin.Groups.Changes.AddActivityParticipant do
  @moduledoc """
  Backs `Activity.add_participant` — adds one profile to an already-created
  activity ("se me olvidó agregar a Luis",
  `design_handoff_seguimiento_pastoral/README.md` Parte 1). Idempotent:
  re-adding an existing participant upserts onto the
  `unique_activity_profile` identity instead of erroring.
  """
  use Ash.Resource.Change

  alias SgAdmin.Groups.ActivityParticipant

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, activity ->
      profile_id = Ash.Changeset.get_argument(changeset, :profile_id)

      ActivityParticipant
      |> Ash.Changeset.for_create(
        :create,
        %{activity_id: activity.id, profile_id: profile_id},
        authorize?: false,
        upsert?: true,
        upsert_identity: :unique_activity_profile
      )
      |> Ash.create!()

      {:ok, activity}
    end)
  end
end
