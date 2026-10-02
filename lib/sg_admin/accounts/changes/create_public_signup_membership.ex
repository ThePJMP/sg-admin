defmodule SgAdmin.Accounts.Changes.CreatePublicSignupMembership do
  @moduledoc """
  Backs `Profile.create_public_signup` (`design_handoff_asistencia`
  ETAPA_9.md §5e). Runs with `authorize?: false` — same pattern as
  `Changes.LogFollowUpOwnerChange` — because this is an unauthenticated
  flow with no real actor; the surface is already minimal (the action's own
  `accept`/`argument` list) and every write here is internally derived, not
  attacker-controlled.

  Desde la Etapa 10 el funnel es un `FollowUpCase` (`enter_follow_up/2`),
  no etapa + responsable sueltos en el perfil.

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

      enter_follow_up(profile, sole_leader_id(group_id))
      log_how_did_you_hear(profile, Ash.Changeset.get_argument(changeset, :how_did_you_hear))

      {:ok, profile}
    end)
  end

  # El responsable es el único líder activo del grupo, si además es elegible
  # (su tipo de grupo admite seguimiento); con 0, varios o un tipo no
  # habilitado queda "sin responsable" y cae en la bandeja del coordinador
  # (ETAPA_9.md §2). Elegir uno no elegible fallaría la validación del caso
  # y revertiría el alta entera.
  defp sole_leader_id(group_id) do
    case active_leaders(group_id) do
      [leader] ->
        if SgAdmin.Groups.EligibleOwners.eligible?(leader.profile_id), do: leader.profile_id

      _ ->
        nil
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

  # Abre un caso en la ruta marcada como destino del alta pública, o en la
  # primera ruta activa (ETAPA_10.md §7.6). Sin rutas (o sin etapas en la
  # elegida) no hay embudo: solo queda el responsable en el perfil.
  defp enter_follow_up(profile, owner_id) do
    with track when not is_nil(track) <- signup_track(),
         {:ok, _case} <-
           Groups.open_follow_up_case(
             %{profile_id: profile.id, track_id: track.id, owner_id: owner_id},
             actor: nil,
             authorize?: false
           ) do
      :ok
    else
      _ -> assign_follow_up_owner(profile, owner_id)
    end
  end

  # Una ruta sin etapas no puede abrir casos, y un intento fallido dentro de
  # esta transacción la revertiría entera — por eso se elige solo entre las
  # rutas que ya tienen etapas activas.
  defp signup_track do
    tracks =
      Enum.filter(Groups.list_follow_up_tracks!(authorize?: false), fn track ->
        Groups.list_track_stages!(track.id, authorize?: false) != []
      end)

    Enum.find(tracks, & &1.public_signup_default?) || List.first(tracks)
  end

  defp assign_follow_up_owner(_profile, nil), do: :ok

  defp assign_follow_up_owner(profile, owner_id) do
    SgAdmin.Accounts.assign_follow_up_owner(profile, %{follow_up_owner_id: owner_id},
      actor: nil,
      authorize?: false
    )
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
