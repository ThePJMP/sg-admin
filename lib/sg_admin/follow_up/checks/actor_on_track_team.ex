defmodule SgAdmin.FollowUp.Checks.ActorOnTrackTeam do
  @moduledoc """
  SimpleCheck for `FollowUpCase` writes (`ETAPA_10.md` §5): true when the
  actor's `Profile` is a `TrackTeamMember` of the case's track with one of
  `roles` (default: any). The track comes from the changeset — the accepted
  `track_id` when opening a case, the record's own otherwise.
  """
  use Ash.Policy.SimpleCheck
  require Ash.Query

  alias SgAdmin.Accounts.Checks.ActorProfile

  def describe(opts), do: "actor is on the track team (roles: #{inspect(roles(opts))})"

  def match?(actor, %{subject: %Ash.Changeset{} = changeset}, opts) do
    with profile_id when not is_nil(profile_id) <- ActorProfile.id(actor),
         track_id when not is_nil(track_id) <- track_id(changeset) do
      roles = roles(opts)

      SgAdmin.FollowUp.TrackTeamMember
      |> Ash.Query.filter(track_id == ^track_id and profile_id == ^profile_id and role in ^roles)
      |> Ash.exists?(authorize?: false)
    else
      _ -> false
    end
  end

  def match?(_actor, _context, _opts), do: false

  defp roles(opts), do: Keyword.get(opts, :roles, [:coordinator, :capture])

  defp track_id(changeset) do
    Ash.Changeset.get_attribute(changeset, :track_id) ||
      Ash.Changeset.get_data(changeset, :track_id)
  end
end
