defmodule SgAdmin.Groups.PublicSignup do
  @moduledoc """
  Public sign-up flow (`/signup/:token`, `design_handoff_asistencia`
  ETAPA_9.md §5e). Creates the `Profile` and then everything Groups-side that
  hangs off it, all in one transaction so a failure anywhere rolls the whole
  sign-up back.

  Lives in Groups (not in an `Accounts.Changes` module) so Accounts doesn't
  have to know about memberships or follow-up. `Accounts.Profile.create_public_signup`
  is now just the bare profile (minimal `accept`, name/phone/consent
  normalization) — callers must go through `register/1` or the new profile
  floats with no group, no case and no way to find it.

  Runs with `authorize?: false` — same pattern as `Changes.LogFollowUpOwnerChange` —
  because this is an unauthenticated flow with no real actor; the surface is
  already minimal (the action's own `accept`/`argument` list) and every write
  here is internally derived, not attacker-controlled.

  Desde la Etapa 10 el funnel es un `FollowUpCase` (`enter_follow_up/2`),
  no etapa + responsable sueltos en el perfil.

  Deviates from the doc on one point (confirmed with the user): it also
  creates a `Membership{kind: :guest}` in the token's group, reusing guest
  tracking so the new `Profile` actually shows up somewhere (`MembersLive`,
  `PeopleLive`) instead of floating with no way to find it — the doc's
  "no crea Membership" predates guest tracking.
  """

  alias SgAdmin.Accounts
  alias SgAdmin.FollowUp
  alias SgAdmin.Groups

  @doc """
  Registers a visitor from the public link. `attrs` takes the
  `Profile.create_public_signup` fields plus `group_id` and
  `how_did_you_hear`. Returns `{:ok, profile}` or `{:error, error}`
  (`Ash.Error.Invalid` for form validation problems).
  """
  @spec register(map()) :: {:ok, Ash.Resource.record()} | {:error, term()}
  def register(%{group_id: group_id} = attrs) do
    Ash.transact(Accounts.Profile, fn ->
      with {:ok, profile} <-
             Accounts.create_public_signup(profile_attrs(attrs, group_id),
               actor: nil,
               authorize?: false
             ),
           {:ok, _membership} <-
             Groups.create_membership(
               %{profile_id: profile.id, group_id: group_id, kind: :guest},
               authorize?: false
             ),
           :ok <- enter_follow_up(profile, sole_leader_id(group_id)),
           :ok <- log_how_did_you_hear(profile, Map.get(attrs, :how_did_you_hear)) do
        profile
      end
    end)
  end

  # The ficha's own fields, plus the phone prefix of the token's organization.
  defp profile_attrs(attrs, group_id) do
    attrs
    |> Map.take([:first_name, :paternal_last_name, :phone, :photo_consent])
    |> Map.put(:default_country_code, Groups.default_country_code(group_id))
  end

  # El responsable es el único líder activo marcado `responsible?` (o, si
  # nadie lo está, el único líder), si además es elegible (su tipo de grupo
  # admite seguimiento); con 0 o varios candidatos, o un tipo no habilitado,
  # queda "sin responsable" y cae en la bandeja del coordinador
  # (ETAPA_9.md §2). Elegir uno no elegible fallaría la validación del caso
  # y revertiría el alta entera.
  defp sole_leader_id(group_id) do
    leaders = active_leaders(group_id)

    case Enum.filter(leaders, & &1.responsible?) do
      [] -> leaders
      responsible -> responsible
    end
    |> case do
      [leader] ->
        if FollowUp.EligibleOwners.eligible?(leader.profile_id), do: leader.profile_id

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
          role: [in: SgAdmin.Groups.Roles.leader_roles()],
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
           FollowUp.open_follow_up_case(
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
      Enum.filter(FollowUp.list_follow_up_tracks!(authorize?: false), fn track ->
        FollowUp.list_track_stages!(track.id, authorize?: false) != []
      end)

    Enum.find(tracks, & &1.public_signup_default?) || List.first(tracks)
  end

  defp assign_follow_up_owner(_profile, nil), do: :ok

  defp assign_follow_up_owner(profile, owner_id) do
    case FollowUp.assign_profile_owner(profile, owner_id, actor: nil, authorize?: false) do
      {:ok, _profile} -> :ok
      {:error, error} -> {:error, error}
    end
  end

  defp log_how_did_you_hear(_profile, nil), do: :ok
  defp log_how_did_you_hear(_profile, ""), do: :ok

  defp log_how_did_you_hear(profile, text) do
    case FollowUp.log_activity(
           %{kind: :note, profile_id: profile.id, body: "Cómo nos conoció: #{text}"},
           actor: nil,
           authorize?: false
         ) do
      {:ok, _activity} -> :ok
      {:error, error} -> {:error, error}
    end
  end
end
