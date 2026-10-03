defmodule SgAdmin.Groups.Checks.ActorManagesProfileGroups do
  @moduledoc """
  SimpleCheck for `Profile`'s `:get_for_detail`/`:update` policies (and,
  via `ActorManagesActivityTarget`, `Activity`'s profile-targeted
  create/update): true when the target profile — resolved
  from the `:id` argument for reads, or from the changeset's `:id` /
  `:profile_id` for writes — holds an active, approved `Membership` in a
  group the actor manages (directly leads, or any of its descendants), per
  `ActorManagesMembershipGroup.managed_group_ids/2`.

  This lets a leader open the full profile-detail view (contact info + group
  list) and edit contact info for people in their own managed subtree,
  without loosening `Profile`'s general `:read` policy that dropdowns/
  listings across the app rely on staying unrestricted.
  """
  use Ash.Policy.SimpleCheck
  require Ash.Query

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup

  def describe(_opts), do: "actor manages a group this profile belongs to"

  def match?(actor, context, _opts) do
    with profile_id when not is_nil(profile_id) <- ActorProfile.id(actor),
         target_id when not is_nil(target_id) <- target_profile_id(context) do
      managed_group_ids = ActorManagesMembershipGroup.managed_group_ids(profile_id)

      SgAdmin.Groups.Membership
      |> Ash.Query.filter(
        profile_id == ^target_id and active == true and approval_status == :approved and
          group_id in ^managed_group_ids
      )
      |> Ash.exists?(authorize?: false)
    else
      _ -> false
    end
  end

  defp target_profile_id(%{subject: %Ash.Query{} = query}) do
    Ash.Query.get_argument(query, :id)
  end

  # A resource keyed by `profile_id` (AttendanceContact) names its target
  # there; Profile's own update changeset names it via the primary key.
  defp target_profile_id(%{subject: %Ash.Changeset{} = changeset}) do
    Ash.Changeset.get_attribute(changeset, :profile_id) ||
      Ash.Changeset.get_data(changeset, :profile_id) ||
      Ash.Changeset.get_data(changeset, :id) || Ash.Changeset.get_attribute(changeset, :id)
  end

  defp target_profile_id(_context), do: nil
end
