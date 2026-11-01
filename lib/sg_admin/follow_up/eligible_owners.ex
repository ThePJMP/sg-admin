defmodule SgAdmin.FollowUp.EligibleOwners do
  @moduledoc """
  Quién puede ser responsable de un caso (`ETAPA_10.md` §4): un perfil con
  una `Membership` activa y aprobada con rol de líder en un grupo cuyo
  `GroupType` tenga `follow_up_assignable?` (los grupos sin tipo cuentan, y
  también los tipos sin ajustes guardados — el default es habilitado), o quien
  esté en el equipo de la ruta y cubra a la persona del caso, aunque no dirija
  ningún grupo. Un líder de varios grupos cuenta mientras uno de ellos sea elegible.

  Es el criterio que usa `Validations.OwnerAssignable` y el que arma los
  selectores de asignación; solo expone nombres y grupos, por eso lee sin
  policy. Solo condiciona asignaciones **nuevas**: quien ya es responsable
  de un caso lo sigue siendo aunque su tipo se deshabilite después.
  """
  require Ash.Query

  @leader_roles SgAdmin.Groups.Roles.leader_roles()

  @doc """
  `[%{id:, name:, label:}]` ordenado por nombre. Líderes de grupos habilitados
  (el label lista solo los grupos elegibles) y, con `track_id:`, el equipo de esa
  ruta: con `person_id:` solo quien cubre a esa persona (`TeamScope`); sin él,
  cualquiera del equipo, y el servidor valida caso por caso.
  """
  def list(opts \\ []) do
    leaders =
      leader_memberships()
      |> Enum.group_by(& &1.profile)
      |> Enum.map(fn {profile, memberships} ->
        groups = memberships |> Enum.map(& &1.group.name) |> Enum.uniq() |> Enum.sort()

        %{
          id: profile.id,
          name: profile.name,
          label: "#{profile.name} · #{Enum.join(groups, ", ")}"
        }
      end)

    team =
      for profile <- team_profiles(opts) do
        %{id: profile.id, name: profile.name, label: "#{profile.name} · Equipo del proceso"}
      end

    (leaders ++ team) |> Enum.uniq_by(& &1.id) |> Enum.sort_by(& &1.name)
  end

  @doc "Whether `profile_id` can be handed a case (same `opts` as `list/1`)."
  def eligible?(profile_id, opts \\ []) do
    leader_memberships(profile_id) != [] or
      Enum.any?(team_profiles(opts), &(&1.id == profile_id))
  end

  # Team members of the route who can take this case. No route: none.
  defp team_profiles(opts) do
    with track_id when not is_nil(track_id) <- opts[:track_id] do
      SgAdmin.FollowUp.TrackTeamMember
      |> Ash.Query.filter(track_id == ^track_id)
      |> Ash.Query.load(:profile)
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.profile)
      |> Enum.uniq_by(& &1.id)
      |> Enum.filter(&covers?(&1, track_id, opts[:person_id]))
    else
      _ -> []
    end
  end

  defp covers?(_profile, _track_id, nil), do: true

  defp covers?(profile, track_id, person_id),
    do: SgAdmin.FollowUp.TeamScope.covers?(profile.id, track_id, person_id)

  defp leader_memberships(profile_id \\ nil) do
    SgAdmin.Groups.Membership
    |> Ash.Query.filter(
      active == true and approval_status == :approved and role in ^@leader_roles
    )
    |> filter_profile(profile_id)
    |> Ash.Query.load([:profile, group: [:group_type]])
    |> Ash.read!(authorize?: false)
    |> Enum.filter(&assignable_group?(&1.group))
  end

  defp filter_profile(query, nil), do: query
  defp filter_profile(query, profile_id), do: Ash.Query.filter(query, profile_id == ^profile_id)

  defp assignable_group?(%{group_type: %{settings: %{follow_up_assignable?: false}}}), do: false
  defp assignable_group?(_group), do: true
end
