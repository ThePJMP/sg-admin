defmodule SgAdmin.Groups.Checks.ActorManagesGroupRecursively do
  @moduledoc """
  True when the actor's `Profile` is a leader (`:leader`, `:sub_leader`, or
  `:coordinator`) of the given `Group`, or of any of its ancestors, walked
  via `parent_id`.

  Replaces `ActorManagesVia`'s fixed relationship-path approach for `Group`:
  since a `Group` can nest to an arbitrary depth (or not nest at all — a
  standalone `:ministry` with no parent), the ancestor chain can't be
  expressed as a small fixed list of `[:zone, :leaders]`-style paths. This
  walks the chain imperatively instead of trying to force unbounded
  recursion through Ash's filter/`exists` expression API.

  Accepts a `:group_id` action argument (for generic actions with no
  record/changeset to resolve a group from) or resolves `group_id`/`id` off
  the changeset or record for `Group`/`Membership`/`Meeting` actions. For
  `Attendance` (which has no direct group FK), resolves the group via its
  `meeting_id`.
  """
  use Ash.Policy.SimpleCheck
  require Ash.Query

  @max_hops 10

  def describe(_opts), do: "actor's profile leads this group or one of its ancestors"

  def match?(actor, context, opts) do
    with profile_id when not is_nil(profile_id) <- SgAdmin.Groups.Checks.ActorProfile.id(actor),
         group_id when not is_nil(group_id) <- group_id(context, opts) do
      leads?(group_id, profile_id, @max_hops)
    else
      _ -> false
    end
  end

  defp group_id(%{subject: %Ash.Query{} = query}, _opts) do
    Ash.Query.get_argument(query, :group_id)
  end

  defp group_id(%{subject: %Ash.ActionInput{} = input}, _opts) do
    Ash.ActionInput.get_argument(input, :group_id)
  end

  defp group_id(%{subject: %Ash.Changeset{} = changeset}, _opts) do
    resource_name = changeset.resource |> Module.split() |> List.last()

    case resource_name do
      "Group" ->
        Ash.Changeset.get_attribute(changeset, :id) || Ash.Changeset.get_data(changeset, :id)

      "Attendance" ->
        meeting_id =
          Ash.Changeset.get_attribute(changeset, :meeting_id) ||
            Ash.Changeset.get_data(changeset, :meeting_id)

        group_id_via_meeting(meeting_id)

      _ ->
        Ash.Changeset.get_attribute(changeset, :group_id) ||
          Ash.Changeset.get_data(changeset, :group_id)
    end
  end

  defp group_id(%{subject: %{group_id: group_id}}, _opts), do: group_id

  defp group_id(%{subject: %{meeting_id: meeting_id}}, _opts) when not is_nil(meeting_id) do
    group_id_via_meeting(meeting_id)
  end

  defp group_id(%{subject: %{id: id, __struct__: resource}}, _opts) do
    if resource |> Module.split() |> List.last() == "Group", do: id
  end

  defp group_id(_context, _opts), do: nil

  defp group_id_via_meeting(nil), do: nil

  defp group_id_via_meeting(meeting_id) do
    case Ash.get(SgAdmin.Groups.Meeting, meeting_id, authorize?: false) do
      {:ok, meeting} -> meeting.group_id
      _ -> nil
    end
  end

  defp leads?(nil, _profile_id, _hops_left), do: false
  defp leads?(_group_id, _profile_id, 0), do: false

  defp leads?(group_id, profile_id, hops_left) do
    SgAdmin.Groups.Group
    |> Ash.Query.filter(id == ^group_id)
    |> Ash.Query.filter(
      exists([:leader_memberships], profile_id == ^profile_id and role in [:leader, :sub_leader, :coordinator])
    )
    |> Ash.exists?(authorize?: false)
    |> case do
      true ->
        true

      false ->
        case Ash.get(SgAdmin.Groups.Group, group_id, authorize?: false) do
          {:ok, %{parent_id: parent_id}} when not is_nil(parent_id) ->
            leads?(parent_id, profile_id, hops_left - 1)

          _ ->
            false
        end
    end
  end
end
