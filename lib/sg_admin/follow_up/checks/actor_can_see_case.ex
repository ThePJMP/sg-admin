defmodule SgAdmin.FollowUp.Checks.ActorCanSeeCase do
  @moduledoc """
  FilterCheck for `FollowUpCase` reads (`ETAPA_10.md` §5): a case is visible
  to its owner, to anyone on the team of its track (they see every case of
  their track, wherever the person sits in the tree), and to leaders who
  manage a group the person belongs to.
  """
  use Ash.Policy.FilterCheck
  require Ash.Query

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup

  # The same rule, reached either on the case itself or through a
  # `follow_up_case` relationship (`CaseCheck`).
  defp visible_expr(nil, profile_id, track_ids, group_ids) do
    expr(
      owner_id == ^profile_id or track_id in ^track_ids or
        exists(
          profile.memberships,
          active == true and approval_status == :approved and group_id in ^group_ids
        )
    )
  end

  defp visible_expr(:follow_up_case, profile_id, track_ids, group_ids) do
    expr(
      exists(
        follow_up_case,
        owner_id == ^profile_id or track_id in ^track_ids or
          exists(
            profile.memberships,
            active == true and approval_status == :approved and group_id in ^group_ids
          )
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
        track_ids =
          SgAdmin.FollowUp.TrackTeamMember
          |> Ash.Query.filter(profile_id == ^profile_id)
          |> Ash.Query.select([:track_id])
          |> Ash.read!(authorize?: false)
          |> Enum.map(& &1.track_id)

        group_ids = ActorManagesMembershipGroup.managed_group_ids(profile_id)

        visible_expr(Keyword.get(opts, :via), profile_id, track_ids, group_ids)
    end
  end
end
