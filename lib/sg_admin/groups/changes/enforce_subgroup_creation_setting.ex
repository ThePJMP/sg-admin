defmodule SgAdmin.Groups.Changes.EnforceSubgroupCreationSetting do
  @moduledoc """
  Restricts `Group` creation according to the parent group's
  `GroupType.settings.allow_leader_subgroups?`, but only when the actor
  leads the parent *itself*. A leader of an ancestor further up (or an
  actor with no profile at all — admin, seeds) can always create a subgroup
  under it, same reasoning as `SgAdmin.Groups.Changes.EnforceMemberCreationMode`:
  ancestor leadership already grants full management of descendant groups,
  see `SgAdmin.Groups.Checks.ActorManagesGroupRecursively`.

  - `false` (default) — the parent's own leader cannot create subgroups;
    only an admin can.
  - `true` — the parent's own leader can create subgroups directly.
  """
  use Ash.Resource.Change

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups.Checks.ActorManagesGroupRecursively

  @roles [:leader, :sub_leader, :coordinator]

  @impl true
  def change(changeset, _opts, context) do
    parent_id = Ash.Changeset.get_attribute(changeset, :parent_id)
    profile_id = ActorProfile.id(context.actor)

    if profile_id && parent_id &&
         ActorManagesGroupRecursively.relation(parent_id, profile_id, @roles) == :self &&
         !allow_leader_subgroups?(parent_id) do
      Ash.Changeset.add_error(changeset,
        field: :parent_id,
        message: "el líder de este grupo no puede crear subgrupos directamente"
      )
    else
      changeset
    end
  end

  defp allow_leader_subgroups?(parent_id) do
    case Ash.get(SgAdmin.Groups.Group, parent_id, authorize?: false, load: [:group_type]) do
      {:ok, %{group_type: %{settings: %{allow_leader_subgroups?: allowed}}}} -> allowed
      _ -> false
    end
  end
end
