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
  @context_key :actor_managed_group_ids

  @impl true
  def describe(opts) do
    roles = Keyword.get(opts, :roles, @default_roles)
    "actor manages the membership's group (roles: #{inspect(roles)})"
  end

  # Walking the group tree is the expensive part of `managed_group_ids/2`
  # (one query per hop, see `descendant_ids/2`), and this check re-runs it
  # from scratch on every independent policy-protected query — a single
  # page like `AttendanceLive`'s roster issues half a dozen separate reads
  # of `Membership`, each paying that cost again for the same actor and the
  # same default `roles`. A caller that already knows it's about to make
  # several such reads can compute the set once (`managed_group_ids/2`) and
  # attach it to each query's context under `context_key/0` (e.g. via the
  # `context:` option on a generated Ash code interface) to skip the
  # recomputation here — this is only ever a cache *hit* short-circuit, the
  # filter is still enforced identically either way, and a query with no
  # such context (or a non-default `roles` opt) simply recomputes as before.
  @impl true
  def filter(actor, authorizer, opts) do
    roles = Keyword.get(opts, :roles, @default_roles)

    group_ids =
      with ^roles <- @default_roles,
           %{@context_key => ids} <- query_context(authorizer) do
        ids
      else
        _ -> managed_group_ids(SgAdmin.Accounts.Checks.ActorProfile.id(actor), roles)
      end

    expr(group_id in ^group_ids)
  end

  defp query_context(%{subject: %{context: context}}), do: context
  defp query_context(_authorizer), do: %{}

  @doc "The context key a caller sets via `context:` to short-circuit `filter/3` — see the moduledoc note above `filter/3`."
  def context_key, do: @context_key

  @doc """
  The set of group ids `profile_id` manages: groups they directly lead
  through an active, approved `Membership` (`roles`, default
  leader/sub_leader/coordinator) plus all descendants of
  those groups. Shared with `ActorManagesProfileGroups`, which needs the
  same "leads this subtree" semantics for a `Profile` (rather than a
  `Membership`) read policy.
  """
  def managed_group_ids(profile_id, roles \\ @default_roles)
  def managed_group_ids(nil, _roles), do: []

  def managed_group_ids(profile_id, roles) do
    led_group_ids =
      SgAdmin.Groups.Membership
      |> Ash.Query.filter(
        profile_id == ^profile_id and role in ^roles and active == true and
          approval_status == :approved
      )
      |> Ash.Query.select([:group_id])
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.group_id)
      |> Enum.uniq()

    led_group_ids ++ descendant_ids(led_group_ids, @max_hops)
  end

  @doc """
  `managed_group_ids/2` for an actor, reading the value `LiveUserAuth` cached in
  the actor's metadata at mount (field policies run once per loaded record, so
  re-walking the tree each time is too costly). Falls back to computing it.
  A permission change shows up after the next page load.
  """
  def managed_group_ids_for(%{__metadata__: %{managed_group_ids: ids}}), do: ids

  def managed_group_ids_for(actor),
    do: managed_group_ids(SgAdmin.Accounts.Checks.ActorProfile.id(actor))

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
