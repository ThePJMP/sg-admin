defmodule SgAdmin.FollowUp.Validations.ParticipantsInScope do
  @moduledoc """
  Each profile id passed in the given argument (a `participant_ids` array
  on `Activity.log`/`add_task`, or a single `profile_id` on
  `add_participant`) must be the actor's own profile or someone the actor
  manages — same scope rule as `AssignedToInScope` for `assigned_to_id`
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
               "solo puedes agregar como participantes a ti mismo o a alguien que gestionas"}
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

    Enum.uniq([actor_profile_id | managed_ids])
  end
end
