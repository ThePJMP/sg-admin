defmodule SgAdmin.FollowUp.OwnerLock do
  @moduledoc """
  Whether the current follow-up owner is out of reach of the actor changing it.

  An owner who sits outside the actor's managed subtree (a mentor assigned
  across groups) is not displaced by the leader of the person's group: only
  admins, system flows (no actor), the track's coordinators, or the owner
  themselves can replace or clear them. No owner, an owner the actor manages,
  or "no change" is never locked.

  Shared by `Validations.OwnerAssignable` (cases) and `OwnerAssignment`
  (profile-level owner, no open case).
  """
  require Ash.Query

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup
  alias SgAdmin.Groups.Membership

  @doc """
  `track_id` is `nil` when there is no case (profile-level owner); `person_id` is
  the case's person, so a network coordinator only unlocks cases of their network.
  """
  def locked?(actor, current_owner_id, new_owner_id, track_id, person_id \\ nil)
  def locked?(_actor, nil, _new_owner_id, _track_id, _person_id), do: false
  def locked?(nil, _current, _new_owner_id, _track_id, _person_id), do: false
  def locked?(%{admin: true}, _current, _new_owner_id, _track_id, _person_id), do: false
  def locked?(_actor, same, same, _track_id, _person_id), do: false

  def locked?(actor, current_owner_id, _new_owner_id, track_id, person_id) do
    case ActorProfile.id(actor) do
      nil ->
        true

      actor_profile_id ->
        actor_profile_id != current_owner_id and
          not coordinator?(actor_profile_id, track_id, person_id) and
          not manages?(actor_profile_id, current_owner_id)
    end
  end

  @message "el responsable actual está fuera de tu alcance: solo él o la coordinación de la ruta pueden cambiarlo"

  def message, do: @message

  defp coordinator?(_profile_id, nil, _person_id), do: false

  defp coordinator?(profile_id, track_id, person_id),
    do: SgAdmin.FollowUp.TeamScope.covers?(profile_id, track_id, person_id, [:coordinator])

  defp manages?(actor_profile_id, owner_id) do
    group_ids = ActorManagesMembershipGroup.managed_group_ids(actor_profile_id)

    Membership
    |> Ash.Query.filter(
      profile_id == ^owner_id and active == true and approval_status == :approved and
        group_id in ^group_ids
    )
    |> Ash.exists?(authorize?: false)
  end
end
