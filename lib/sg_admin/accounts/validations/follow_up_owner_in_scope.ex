defmodule SgAdmin.Accounts.Validations.FollowUpOwnerInScope do
  @moduledoc """
  For `Profile.assign_follow_up_owner`: `follow_up_owner_id`, when set, must
  be the actor's own profile or someone the actor manages — same criterion
  as `SgAdmin.FollowUp.Validations.AssignedToInScope` for `Activity.assigned_to`
  (`design_handoff_asistencia/ETAPA_9.md` §2: "quien gestiona los grupos de
  la persona, a alguien que gestiona o a sí mismo"). `nil` (quitar
  responsable) is always valid.
  """
  use Ash.Resource.Validation

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup

  @impl true
  def atomic(_changeset, _opts, _context) do
    {:not_atomic, "requires reading related profile/membership data"}
  end

  @impl true
  def validate(_changeset, _opts, %{actor: nil}), do: :ok

  def validate(changeset, _opts, context) do
    case Ash.Changeset.get_argument_or_attribute(changeset, :follow_up_owner_id) do
      nil ->
        :ok

      follow_up_owner_id ->
        actor_profile_id = ActorProfile.id(context.actor)

        cond do
          follow_up_owner_id == actor_profile_id ->
            :ok

          in_scope?(actor_profile_id, follow_up_owner_id) ->
            :ok

          true ->
            {:error,
             field: :follow_up_owner_id,
             message: "solo puedes asignar como responsable a ti mismo o a alguien que gestionas"}
        end
    end
  end

  defp in_scope?(nil, _follow_up_owner_id), do: false

  defp in_scope?(actor_profile_id, follow_up_owner_id) do
    require Ash.Query

    managed_group_ids = ActorManagesMembershipGroup.managed_group_ids(actor_profile_id)

    SgAdmin.Groups.Membership
    |> Ash.Query.filter(
      profile_id == ^follow_up_owner_id and active == true and approval_status == :approved and
        group_id in ^managed_group_ids
    )
    |> Ash.exists?(authorize?: false)
  end
end
