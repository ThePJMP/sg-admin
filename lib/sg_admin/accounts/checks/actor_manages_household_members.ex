defmodule SgAdmin.Accounts.Checks.ActorManagesHouseholdMembers do
  @moduledoc """
  Policy check for `Household`'s `create`/`update`/`destroy`
  (`design_handoff_asistencia/ETAPA_9.md` §9c/§4): true if the actor manages
  the groups of some member of the household — `ActorManagesProfileGroups`'s
  logic, applied across every current member instead of a single profile.

  On `create` there are no members yet (the household doesn't exist), so it
  checks the founding `profile_id` argument instead — same criterion, just
  against the one profile about to join.
  """
  use Ash.Policy.SimpleCheck
  require Ash.Query

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup

  def describe(_opts), do: "actor manages the groups of some member of this household"

  def match?(actor, %{subject: %Ash.Changeset{action_type: :create} = changeset}, _opts) do
    with actor_profile_id when not is_nil(actor_profile_id) <- ActorProfile.id(actor),
         target_id when not is_nil(target_id) <-
           Ash.Changeset.get_argument(changeset, :profile_id) do
      manages_profile?(actor_profile_id, target_id)
    else
      _ -> false
    end
  end

  def match?(actor, context, _opts) do
    with actor_profile_id when not is_nil(actor_profile_id) <- ActorProfile.id(actor),
         household_id when not is_nil(household_id) <- target_household_id(context) do
      manages_household?(actor_profile_id, household_id)
    else
      _ -> false
    end
  end

  defp target_household_id(%{subject: %Ash.Changeset{} = changeset}) do
    Ash.Changeset.get_data(changeset, :id)
  end

  defp target_household_id(_context), do: nil

  defp manages_profile?(actor_profile_id, target_profile_id) do
    managed_group_ids = ActorManagesMembershipGroup.managed_group_ids(actor_profile_id)

    SgAdmin.Groups.Membership
    |> Ash.Query.filter(
      profile_id == ^target_profile_id and active == true and approval_status == :approved and
        group_id in ^managed_group_ids
    )
    |> Ash.exists?(authorize?: false)
  end

  defp manages_household?(actor_profile_id, household_id) do
    managed_group_ids = ActorManagesMembershipGroup.managed_group_ids(actor_profile_id)

    SgAdmin.Groups.Membership
    |> Ash.Query.filter(
      active == true and approval_status == :approved and group_id in ^managed_group_ids and
        profile.household_id == ^household_id
    )
    |> Ash.exists?(authorize?: false)
  end
end
