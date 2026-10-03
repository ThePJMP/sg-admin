defmodule SgAdmin.FollowUp.EligibleOwners do
  @moduledoc """
  Quién puede ser responsable de un caso (`ETAPA_10.md` §4): un perfil con
  una `Membership` activa y aprobada con rol de líder en un grupo cuyo
  `GroupType` tenga `follow_up_assignable?` (los grupos sin tipo cuentan, y
  también los tipos sin ajustes guardados — el default es habilitado).
  Un líder de varios grupos cuenta mientras uno de ellos sea elegible.

  Es el criterio que usa `Validations.OwnerAssignable` y el que arma los
  selectores de asignación; solo expone nombres y grupos, por eso lee sin
  policy. Solo condiciona asignaciones **nuevas**: quien ya es responsable
  de un caso lo sigue siendo aunque su tipo se deshabilite después.
  """
  require Ash.Query

  @leader_roles [:leader, :sub_leader, :coordinator]

  @doc "`[%{id:, name:, label:}]` ordenado por nombre; el label lista solo los grupos elegibles."
  def list do
    leader_memberships()
    |> Enum.group_by(& &1.profile)
    |> Enum.map(fn {profile, memberships} ->
      groups = memberships |> Enum.map(& &1.group.name) |> Enum.uniq() |> Enum.sort()
      %{id: profile.id, name: profile.name, label: "#{profile.name} · #{Enum.join(groups, ", ")}"}
    end)
    |> Enum.sort_by(& &1.name)
  end

  @doc "Whether `profile_id` can be handed a case."
  def eligible?(profile_id) do
    leader_memberships(profile_id) != []
  end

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
