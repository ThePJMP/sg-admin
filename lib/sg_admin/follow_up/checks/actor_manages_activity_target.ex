defmodule SgAdmin.FollowUp.Checks.ActorManagesActivityTarget do
  @moduledoc """
  Policy check for `Activity`'s `create`/`update` actions
  (`design_handoff_asistencia/ETAPA_8.md` §2) — branches on which target FK
  is set, the only place `Activity`'s soft "target one of three things"
  shape has any real logic:

    * `profile_id` set — defers to `ActorManagesProfileGroups` (the actor
      manages a group the profile belongs to, recursively).
    * `group_id` set — defers to `ActorManagesGroupRecursively` (the actor
      leads the group itself or one of its ancestors).
    * `event_id` set — resolves the event's organizing group (an
      organization-scoped event has none, so this always fails and falls
      through to the `ActorIsAdmin` bypass) and walks the same ancestor
      chain via `ActorManagesGroupRecursively.relation/3`.
    * none set — a target-less, personal activity: always authorized: it's
      the actor's own.
  """
  use Ash.Policy.SimpleCheck

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups.Checks.{ActorManagesGroupRecursively, ActorManagesProfileGroups}

  def describe(_opts), do: "actor manages this activity's target"

  def match?(actor, %{subject: %Ash.Changeset{} = changeset} = context, opts) do
    cond do
      target(changeset, :profile_id) -> ActorManagesProfileGroups.match?(actor, context, opts)
      target(changeset, :group_id) -> ActorManagesGroupRecursively.match?(actor, context, opts)
      event_id = target(changeset, :event_id) -> event_match?(actor, event_id)
      true -> true
    end
  end

  def match?(_actor, _context, _opts), do: false

  defp target(changeset, field) do
    Ash.Changeset.get_attribute(changeset, field) || Ash.Changeset.get_data(changeset, field)
  end

  defp event_match?(actor, event_id) do
    with profile_id when not is_nil(profile_id) <- ActorProfile.id(actor),
         {:ok, %{group_id: group_id}} when not is_nil(group_id) <-
           Ash.get(SgAdmin.Groups.Event, event_id, authorize?: false) do
      ActorManagesGroupRecursively.relation(group_id, profile_id) != :none
    else
      _ -> false
    end
  end
end
