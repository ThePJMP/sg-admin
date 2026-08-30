defmodule SgAdmin.Groups.Checks.ActorManagesMembershipGroup do
  @moduledoc """
  FilterCheck for Membership read policy: only allows reading memberships
  for groups the actor manages — groups they directly lead (as
  leader/sub_leader/coordinator) or any of their descendants.

  This is the read-safe counterpart to `ActorManagesGroupRecursively` (a
  SimpleCheck). SimpleCheck is called with the Ash.Query as subject for read
  actions, making per-record filtering impossible; FilterCheck is required
  here because it produces a SQL expression (`group_id IN [...]`) that Ash
  can push to the database.
  """
  use Ash.Policy.FilterCheck
  require Ash.Query

  @default_roles [:leader, :sub_leader, :coordinator]
  @max_hops 10

  @impl true
  def describe(opts) do
    roles = Keyword.get(opts, :roles, @default_roles)
    "actor manages the membership's group (roles: #{inspect(roles)})"
  end

  @impl true
  def filter(actor, _authorizer, opts) do
    roles = Keyword.get(opts, :roles, @default_roles)
    profile_id = SgAdmin.Groups.Checks.ActorProfile.id(actor)
    group_ids = managed_group_ids(profile_id, roles)

    expr(group_id in ^group_ids)
  end

  @doc """
  The set of group ids `profile_id` manages: groups they directly lead
  (`roles`, default leader/sub_leader/coordinator) plus all descendants of
  those groups. Shared with `ActorManagesProfileGroups`, which needs the
  same "leads this subtree" semantics for a `Profile` (rather than a
  `Membership`) read policy.
  """
  def managed_group_ids(profile_id, roles \\ @default_roles)
  def managed_group_ids(nil, _roles), do: []

  def managed_group_ids(profile_id, roles) do
    led_group_ids =
      SgAdmin.Groups.Membership
      |> Ash.Query.filter(profile_id == ^profile_id and role in ^roles)
      |> Ash.Query.select([:group_id])
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.group_id)
      |> Enum.uniq()

    led_group_ids ++ descendant_ids(led_group_ids, @max_hops)
  end

  defp descendant_ids(_frontier, 0), do: []
  defp descendant_ids([], _hops_left), do: []

  defp descendant_ids(frontier, hops_left) do
    children =
      SgAdmin.Groups.Group
      |> Ash.Query.filter(parent_id in ^frontier)
      |> Ash.Query.select([:id])
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.id)

    children ++ descendant_ids(children, hops_left - 1)
  end
end
