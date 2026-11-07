defmodule SgAdmin.FollowUp.Checks.ActorCanReadActivity do
  @moduledoc """
  FilterCheck for `Activity`'s read policy: an actor reads activities they
  wrote, were assigned, or took part in, plus those about a person, group or
  event inside the subtree they manage (`ActorManagesMembershipGroup`). Admins
  bypass. Personal activities (no target) stay with their author.
  """
  use Ash.Policy.FilterCheck

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup

  @impl true
  def describe(_opts), do: "actor wrote, took part in, or manages the target of the activity"

  @impl true
  def filter(actor, _authorizer, _opts) do
    pid = ActorProfile.id(actor)
    ids = ActorManagesMembershipGroup.managed_group_ids_for(actor)

    expr(
      created_by_id == ^pid or assigned_to_id == ^pid or
        exists(activity_participants, profile_id == ^pid) or group_id in ^ids or
        exists(event, group_id in ^ids) or
        exists(
          profile.memberships,
          active == true and approval_status == :approved and group_id in ^ids
        )
    )
  end
end
