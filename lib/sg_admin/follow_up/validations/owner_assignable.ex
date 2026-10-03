defmodule SgAdmin.FollowUp.Validations.OwnerAssignable do
  @moduledoc """
  For `FollowUpCase.open_case`/`assign_owner` (`ETAPA_10.md` §4): `owner_id`,
  when set, must be a person who actually leads a group of a type enabled
  for follow-up (`EligibleOwners.eligible?/1`) and the actor must be allowed to hand
  the case to them: admins, the track's coordinators and system flows (no
  actor) can pick any eligible leader; anyone else only themselves or
  someone they manage (same scope rule as
  `Accounts.Validations.FollowUpOwnerInScope`). `nil` (sin asignar) is
  always valid.
  """
  use Ash.Resource.Validation
  require Ash.Query

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup
  alias SgAdmin.FollowUp.EligibleOwners

  @impl true
  def atomic(_changeset, _opts, _context) do
    {:not_atomic, "requires reading memberships and the track team"}
  end

  @impl true
  def validate(changeset, _opts, context) do
    case Ash.Changeset.get_attribute(changeset, :owner_id) do
      nil ->
        :ok

      owner_id ->
        cond do
          not EligibleOwners.eligible?(owner_id) ->
            {:error,
             field: :owner_id,
             message:
               "solo puede ser responsable quien dirige un grupo de un tipo habilitado para seguimiento"}

          authority?(changeset, context.actor, owner_id) ->
            :ok

          true ->
            {:error,
             field: :owner_id, message: "solo puedes asignar a ti mismo o a alguien que gestionas"}
        end
    end
  end

  defp authority?(_changeset, nil, _owner_id), do: true
  defp authority?(_changeset, %{admin: true}, _owner_id), do: true

  defp authority?(changeset, actor, owner_id) do
    actor_profile_id = ActorProfile.id(actor)

    coordinator?(changeset, actor_profile_id) or owner_id == actor_profile_id or
      manages?(actor_profile_id, owner_id)
  end

  defp coordinator?(_changeset, nil), do: false

  defp coordinator?(changeset, actor_profile_id) do
    track_id =
      Ash.Changeset.get_attribute(changeset, :track_id) ||
        Ash.Changeset.get_data(changeset, :track_id)

    SgAdmin.FollowUp.TrackTeamMember
    |> Ash.Query.filter(
      track_id == ^track_id and profile_id == ^actor_profile_id and role == :coordinator
    )
    |> Ash.exists?(authorize?: false)
  end

  defp manages?(nil, _owner_id), do: false

  defp manages?(actor_profile_id, owner_id) do
    group_ids = ActorManagesMembershipGroup.managed_group_ids(actor_profile_id)

    SgAdmin.Groups.Membership
    |> Ash.Query.filter(
      profile_id == ^owner_id and active == true and approval_status == :approved and
        group_id in ^group_ids
    )
    |> Ash.exists?(authorize?: false)
  end
end
