defmodule SgAdmin.Groups.PendingApprovals do
  @moduledoc """
  Member suggestions waiting for the actor's answer: pending memberships in
  groups where the actor is a *strict ancestor* leader (or an admin), the same
  rule `Membership.approve` / `reject` enforce. The oldest wait first, with
  the days they have been waiting, so a stuck suggestion shows up on Hoy
  instead of only inside each group's roster.
  """
  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups
  alias SgAdmin.Groups.Checks.ActorManagesGroupRecursively

  @type entry :: %{membership: struct(), days: non_neg_integer()}

  @spec for_actor(struct(), Date.t()) :: [entry()]
  def for_actor(actor, today) do
    Groups.list_group_memberships!(
      actor: actor,
      query: [
        filter: [approval_status: :pending, active: true],
        sort: [inserted_at: :asc]
      ],
      load: [:profile, :group]
    )
    |> Enum.filter(&approver?(actor, &1))
    |> Enum.map(fn m ->
      %{membership: m, days: max(Date.diff(today, SgAdmin.LocalDate.from_utc(m.inserted_at)), 0)}
    end)
  end

  defp approver?(%{admin: true}, _membership), do: true

  defp approver?(actor, membership),
    do:
      ActorManagesGroupRecursively.relation(membership.group_id, ActorProfile.id(actor)) ==
        :ancestor
end
