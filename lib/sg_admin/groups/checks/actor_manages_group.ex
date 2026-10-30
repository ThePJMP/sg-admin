defmodule SgAdmin.Groups.Checks.ActorManagesGroup do
  @moduledoc """
  FilterCheck for `Group` field policies: true for the groups the actor
  manages (leads directly, or any descendant).
  """
  use Ash.Policy.FilterCheck

  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup

  @impl true
  def describe(_opts), do: "actor manages this group"

  @impl true
  def filter(actor, _authorizer, _opts) do
    group_ids = ActorManagesMembershipGroup.managed_group_ids_for(actor)
    expr(id in ^group_ids)
  end
end
