defmodule SgAdmin.FollowUp.Validations.AssignedToInScope do
  @moduledoc """
  For `Activity.add_task`: `assigned_to_id`, when set, must be the actor's
  own profile or someone the actor manages — a leader can hand a task to a
  sub-leader, or to a leader of a superior group, same as who they could
  assign it to per `design_handoff_asistencia/ETAPA_8.md` §2 ("asignar:
  assigned_to debe ser alguien que el actor gestiona, o él mismo"). Lives in
  the action, not the policy — unlike `ActorManagesActivityTarget`, this
  isn't about whether the actor may act on the *target*, but about who the
  task may be handed to.
  """
  use Ash.Resource.Validation

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup

  @impl true
  def atomic(_changeset, _opts, _context) do
    {:not_atomic, "requires reading related profile/membership data"}
  end

  @impl true
  # No actor: an internal, already-trusted call (e.g.
  # `GenerateNextRecurrence` regenerating a recurring task with its
  # existing assignment) — not a real request, nothing to check.
  def validate(_changeset, _opts, %{actor: nil}), do: :ok

  def validate(changeset, _opts, context) do
    case Ash.Changeset.get_argument_or_attribute(changeset, :assigned_to_id) do
      nil ->
        :ok

      assigned_to_id ->
        actor_profile_id = ActorProfile.id(context.actor)

        cond do
          assigned_to_id == actor_profile_id ->
            :ok

          in_scope?(actor_profile_id, assigned_to_id) ->
            :ok

          true ->
            {:error,
             field: :assigned_to_id,
             message: "solo puedes asignar tareas a ti mismo o a alguien que gestionas"}
        end
    end
  end

  defp in_scope?(nil, _assigned_to_id), do: false

  defp in_scope?(actor_profile_id, assigned_to_id) do
    require Ash.Query

    managed_group_ids = ActorManagesMembershipGroup.managed_group_ids(actor_profile_id)

    SgAdmin.Groups.Membership
    |> Ash.Query.filter(
      profile_id == ^assigned_to_id and active == true and approval_status == :approved and
        group_id in ^managed_group_ids
    )
    |> Ash.exists?(authorize?: false)
  end
end
