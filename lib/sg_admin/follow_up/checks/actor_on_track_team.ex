defmodule SgAdmin.FollowUp.Checks.ActorOnTrackTeam do
  @moduledoc """
  SimpleCheck for `FollowUpCase` writes (`ETAPA_10.md` §5): true when the
  actor's `Profile` is a `TrackTeamMember` of the case's track with one of
  `roles` (default: any) whose scope covers the case's person. Track and person
  come from the changeset — the accepted `track_id`/`profile_id` when opening a
  case, the record's own otherwise.
  """
  use Ash.Policy.SimpleCheck
  require Ash.Query

  alias SgAdmin.Accounts.Checks.ActorProfile

  def describe(opts), do: "actor is on the track team (roles: #{inspect(roles(opts))})"

  def match?(actor, %{subject: %Ash.Changeset{} = changeset}, opts) do
    with profile_id when not is_nil(profile_id) <- ActorProfile.id(actor),
         track_id when not is_nil(track_id) <- attribute(changeset, :track_id) do
      SgAdmin.FollowUp.TeamScope.covers?(
        profile_id,
        track_id,
        attribute(changeset, :profile_id),
        roles(opts)
      )
    else
      _ -> false
    end
  end

  def match?(_actor, _context, _opts), do: false

  defp roles(opts), do: Keyword.get(opts, :roles, [:coordinator, :capture])

  defp attribute(changeset, name) do
    Ash.Changeset.get_attribute(changeset, name) || Ash.Changeset.get_data(changeset, name)
  end
end
