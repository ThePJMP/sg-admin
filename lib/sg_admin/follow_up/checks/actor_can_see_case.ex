defmodule SgAdmin.FollowUp.Checks.ActorCanSeeCase do
  @moduledoc """
  FilterCheck for `FollowUpCase` reads (`ETAPA_10.md` §5): a case is visible
  to its owner, to the team of its track within their scope (the whole route,
  or the networks they cover), and to leaders who manage a group the person
  belongs to.
  """
  use Ash.Policy.FilterCheck
  require Ash.Query

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup

  # The same rule, reached either on the case itself or through a
  # `follow_up_case` relationship (`CaseCheck`). A team member sees every case
  # of the routes they cover entirely, and only the cases of people in their
  # network for the routes they cover by network (`TeamScope`).
  defp visible_expr(nil, profile_id, coverage, group_ids),
    do: case_expr(profile_id, coverage, group_ids)

  defp visible_expr(:follow_up_case, profile_id, coverage, group_ids) do
    inner = case_expr(profile_id, coverage, group_ids)
    expr(exists(follow_up_case, ^inner))
  end

  defp case_expr(profile_id, coverage, group_ids) do
    whole_route_ids = for {track_id, :all} <- coverage, do: track_id

    by_network =
      Enum.reduce(coverage, expr(false), fn
        {_track_id, :all}, acc ->
          acc

        {track_id, network_ids}, acc ->
          expr(
            ^acc or
              (track_id == ^track_id and
                 exists(
                   profile.memberships,
                   active == true and approval_status == :approved and group_id in ^network_ids
                 ))
          )
      end)

    expr(
      owner_id == ^profile_id or track_id in ^whole_route_ids or ^by_network or
        exists(
          profile.memberships,
          active == true and approval_status == :approved and group_id in ^group_ids
        )
    )
  end

  @impl true
  def describe(_opts), do: "actor owns the case, is on its track team or manages the person"

  @impl true
  def filter(actor, _authorizer, opts) do
    case ActorProfile.id(actor) do
      nil ->
        expr(false)

      profile_id ->
        coverage = SgAdmin.FollowUp.TeamScope.coverage(profile_id)
        group_ids = ActorManagesMembershipGroup.managed_group_ids(profile_id)

        visible_expr(Keyword.get(opts, :via), profile_id, coverage, group_ids)
    end
  end
end
