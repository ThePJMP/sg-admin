defmodule SgAdmin.Accounts.Changes.CreatePublicSignupMembership do
  @moduledoc """
  Backs `Profile.create_public_signup` (`design_handoff_asistencia`
  ETAPA_9.md §5e). Runs with `authorize?: false` — same pattern as
  `Changes.LogFollowUpOwnerChange` — because this is an unauthenticated
  flow with no real actor; the surface is already minimal (the action's own
  `accept`/`argument` list) and every write here is internally derived, not
  attacker-controlled.

  Deviates from the doc on one point (confirmed with the user): it also
  creates a `Membership{kind: :guest}` in the token's group, reusing guest
  tracking so the new `Profile` actually shows up somewhere (`MembersLive`,
  `PersonasLive`) instead of floating with no way to find it — the doc's
  "no crea Membership" predates guest tracking.
  """
  use Ash.Resource.Change

  alias SgAdmin.Groups

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn changeset, profile ->
      group_id = Ash.Changeset.get_argument(changeset, :group_id)

      {:ok, _membership} =
        Groups.create_membership(%{profile_id: profile.id, group_id: group_id, kind: :guest},
          authorize?: false
        )

      assign_follow_up_owner(profile, group_id)
      enter_consolidation_funnel(profile)
      log_how_did_you_hear(profile, Ash.Changeset.get_argument(changeset, :how_did_you_hear))

      {:ok, profile}
    end)
  end

  # "Sin responsable" si no hay exactamente un líder activo — el doc deja
  # ese caso caer en el tablero de consolidación (fuera de alcance por
  # ahora); aquí simplemente no asigna.
  defp assign_follow_up_owner(profile, group_id) do
    case active_leaders(group_id) do
      [leader] ->
        SgAdmin.Accounts.assign_follow_up_owner(profile, %{follow_up_owner_id: leader.profile_id},
          actor: nil,
          authorize?: false
        )

      _ ->
        :ok
    end
  end

  defp active_leaders(group_id) do
    Groups.list_group_memberships!(
      authorize?: false,
      query: [
        filter: [
          group_id: group_id,
          role: [in: [:leader, :sub_leader, :coordinator]],
          active: true,
          kind: :member
        ]
      ]
    )
  end

  # Entra en la primera etapa activa del embudo (ETAPA_9.md §2: "lo pone en
  # la primera etapa activa"). Sin etapas configuradas, queda fuera.
  defp enter_consolidation_funnel(profile) do
    case Groups.list_consolidation_stages!(authorize?: false) do
      [first | _] ->
        SgAdmin.Accounts.set_consolidation_stage(profile, %{consolidation_stage_id: first.id},
          actor: nil,
          authorize?: false
        )

      [] ->
        :ok
    end
  end

  defp log_how_did_you_hear(_profile, nil), do: :ok
  defp log_how_did_you_hear(_profile, ""), do: :ok

  defp log_how_did_you_hear(profile, text) do
    Groups.log_activity(%{kind: :note, profile_id: profile.id, body: "Cómo nos conoció: #{text}"},
      actor: nil,
      authorize?: false
    )
  end
end
