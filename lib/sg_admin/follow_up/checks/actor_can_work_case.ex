defmodule SgAdmin.FollowUp.Checks.ActorCanWorkCase do
  @moduledoc """
  SimpleCheck for writes that hang off a case but aren't the case itself
  (`CaseCheck.mark`/`clear`, `ETAPA_10.md` §5): true for the case's owner,
  its track's coordinators and leaders who manage the person — the same
  people who may move the case through stages. The case comes from the
  changeset's `follow_up_case_id`.
  """
  use Ash.Policy.SimpleCheck
  require Ash.Query

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup

  def describe(_opts), do: "actor owns, coordinates or manages the person of this case"

  def match?(actor, %{subject: %Ash.Changeset{} = changeset}, _opts) do
    with profile_id when not is_nil(profile_id) <- ActorProfile.id(actor),
         case_id when not is_nil(case_id) <- case_id(changeset),
         {:ok, follow_up} <- Ash.get(SgAdmin.FollowUp.FollowUpCase, case_id, authorize?: false) do
      follow_up.owner_id == profile_id or coordinator?(follow_up, profile_id) or
        manages?(follow_up, profile_id)
    else
      _ -> false
    end
  end

  def match?(_actor, _context, _opts), do: false

  defp case_id(changeset) do
    Ash.Changeset.get_attribute(changeset, :follow_up_case_id) ||
      Ash.Changeset.get_data(changeset, :follow_up_case_id)
  end

  defp coordinator?(follow_up, profile_id) do
    SgAdmin.FollowUp.TrackTeamMember
    |> Ash.Query.filter(
      track_id == ^follow_up.track_id and profile_id == ^profile_id and role == :coordinator
    )
    |> Ash.exists?(authorize?: false)
  end

  defp manages?(follow_up, profile_id) do
    group_ids = ActorManagesMembershipGroup.managed_group_ids(profile_id)

    SgAdmin.Groups.Membership
    |> Ash.Query.filter(
      profile_id == ^follow_up.profile_id and active == true and approval_status == :approved and
        group_id in ^group_ids
    )
    |> Ash.exists?(authorize?: false)
  end
end
