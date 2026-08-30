defmodule SgAdmin.Groups.Validations.EnforceExclusiveMembership do
  @moduledoc """
  When the target group's `GroupType.settings.exclusive_membership?` is
  true, a `Profile` can only hold one active, approved `Membership` in a
  group of that type at a time: creating, reactivating, or approving a
  `Membership` that would leave the profile active+approved in a
  *different* group of the same type fails.

  Only active+approved memberships count, on both sides — a `:pending`
  membership under review, or one the profile has already left, doesn't
  block a new one and isn't blocked by one, same reasoning as
  `SgAdmin.Groups.Changes.EnforceMemberCreationMode`.
  """
  use Ash.Resource.Validation

  require Ash.Query

  alias SgAdmin.Groups.{Group, Membership}

  @impl true
  def atomic(_changeset, _opts, _context) do
    {:not_atomic, "requires reading sibling memberships from the database"}
  end

  @impl true
  def validate(changeset, _opts, _context) do
    active? = Ash.Changeset.get_attribute(changeset, :active)
    approval_status = Ash.Changeset.get_attribute(changeset, :approval_status)

    if active? && approval_status == :approved do
      check_exclusivity(changeset)
    else
      :ok
    end
  end

  defp check_exclusivity(changeset) do
    profile_id = Ash.Changeset.get_attribute(changeset, :profile_id)
    group_id = Ash.Changeset.get_attribute(changeset, :group_id)

    case Ash.get(Group, group_id, authorize?: false, load: [:group_type]) do
      {:ok, %Group{group_type: %{id: group_type_id, settings: %{exclusive_membership?: true}}}} ->
        validate_no_other_membership(profile_id, group_type_id, group_id)

      _ ->
        :ok
    end
  end

  defp validate_no_other_membership(profile_id, group_type_id, group_id) do
    Membership
    |> Ash.Query.filter(
      profile_id == ^profile_id and
        active == true and
        approval_status == :approved and
        group_id != ^group_id and
        group.group_type_id == ^group_type_id
    )
    |> Ash.exists?(authorize?: false)
    |> case do
      true ->
        {:error,
         field: :group_id, message: "esta persona ya pertenece a otro grupo de este mismo tipo"}

      false ->
        :ok
    end
  end
end
