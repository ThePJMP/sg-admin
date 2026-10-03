defmodule SgAdmin.Accounts.Changes.LogFollowUpOwnerChange do
  @moduledoc """
  Backs `Profile.assign_follow_up_owner` — after a real change to
  `follow_up_owner_id`, autogenerates an `Activity{kind: :handoff}` on this
  profile via `FollowUp.Activity.log_handoff` (`design_handoff_asistencia`
  ETAPA_9.md §2: "Activity{kind: :handoff} autogenerada al cambiar"). A
  no-op reassignment (same owner as before) logs nothing.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn changeset, profile ->
      previous_id = Ash.Changeset.get_data(changeset, :follow_up_owner_id)
      new_id = profile.follow_up_owner_id

      if previous_id != new_id do
        log_handoff(profile, previous_id, new_id, context.actor)
      end

      {:ok, profile}
    end)
  end

  defp log_handoff(profile, previous_id, new_id, actor) do
    body = "Responsable de seguimiento: #{owner_name(previous_id)} → #{owner_name(new_id)}"

    SgAdmin.FollowUp.log_handoff!(%{body: body, profile_id: profile.id},
      actor: actor,
      authorize?: false
    )
  end

  defp owner_name(nil), do: "sin asignar"

  defp owner_name(profile_id) do
    case Ash.get(SgAdmin.Accounts.Profile, profile_id, authorize?: false) do
      {:ok, profile} -> profile.name
      {:error, _} -> "sin asignar"
    end
  end
end
