defmodule SgAdmin.Groups.Checks.ActorManagesProfile do
  @moduledoc """
  FilterCheck for `Profile`'s contact-field policies: true for profiles with an
  active, approved `Membership` in a group the actor manages. Per-record
  counterpart of `ActorManagesProfileGroups` (a SimpleCheck, which can't
  filter reads — field policies need an expression).
  """
  use Ash.Policy.FilterCheck

  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup

  @impl true
  def describe(_opts), do: "actor manages a group this profile belongs to"

  @impl true
  def filter(actor, _authorizer, _opts) do
    group_ids = ActorManagesMembershipGroup.managed_group_ids_for(actor)

    expr(
      exists(
        memberships,
        active == true and approval_status == :approved and group_id in ^group_ids
      )
    )
  end
end
