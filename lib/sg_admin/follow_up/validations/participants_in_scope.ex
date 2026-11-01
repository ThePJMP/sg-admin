defmodule SgAdmin.FollowUp.Validations.ParticipantsInScope do
  @moduledoc """
  Each profile id passed in the given argument (a `participant_ids` array
  on `Activity.log`/`add_task`, or a single `profile_id` on
  `add_participant`) must be the actor's own profile, someone the actor
  manages, or anyone with a platform login (church staff who accompany a
  visit without belonging to the group) — looser than `AssignedToInScope`,
  because a participant only joins a visit that already happened
  (Etapa 9c, participantes múltiples (commit fee688b)). Takes the
  argument name as an option so it can back both a list-typed and a
  scalar-typed argument.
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

  def validate(changeset, opts, context) do
    field = Keyword.fetch!(opts, :argument)

    case Ash.Changeset.get_argument(changeset, field) do
      nil ->
        :ok

      value ->
        ids = value |> List.wrap() |> Enum.uniq()
        actor_profile_id = ActorProfile.id(context.actor)
        in_scope_ids = in_scope_profile_ids(ids, actor_profile_id)

        case Enum.reject(ids, &(&1 in in_scope_ids)) do
          [] ->
            :ok

          _ ->
            {:error,
             field: field,
             message:
               "solo puedes agregar como participantes a personas con acceso a la plataforma o a alguien que gestionas"}
        end
    end
  end

  defp in_scope_profile_ids(_ids, nil), do: []

  defp in_scope_profile_ids(ids, actor_profile_id) do
    require Ash.Query

    managed_group_ids = ActorManagesMembershipGroup.managed_group_ids(actor_profile_id)

    managed_ids =
      SgAdmin.Groups.Membership
      |> Ash.Query.filter(
        profile_id in ^ids and active == true and approval_status == :approved and
          group_id in ^managed_group_ids
      )
      |> Ash.Query.select([:profile_id])
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.profile_id)

    login_ids =
      SgAdmin.Accounts.Profile
      |> Ash.Query.filter(id in ^ids and not is_nil(user_id))
      |> Ash.Query.select([:id])
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.id)

    Enum.uniq([actor_profile_id | managed_ids ++ login_ids])
  end
end
