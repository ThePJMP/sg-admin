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
  `MeetingAttendanceGroup` and `MeetingAttendanceTitle` (which represent a
  group other than the one being authorized against), resolves the group via
  `meeting_id` instead, scoping authorization to the meeting's organizing
  group rather than the group or title scope being attached, since attaching
  mutates the attached roster's data on the organizer's behalf.

  For `Attendance`, day-to-day status updates come from the meeting's
  organizing group's leader, OR the leader of the row's own reporting
  source (`source_meeting_attendance_group`'s `group_id`, when the row came
  from an attached group rather than an attached title), OR the leader of
  *any* other group attached to the same meeting that the row's `profile`
  also belongs to. The third clause matters because a profile can hold
  `Membership` in more than one group attached to the same meeting — e.g. a
  mentor who's both a direct disciple of one mentoría and the leader of
  their own nested one — in which case only one `Attendance` row exists
  (per `unique_meeting_profile`) and it's stamped with whichever attached
  group's `GenerateAttendancesForGroup` ran first, not necessarily the
  profile's own group. Without this clause, that mentor would lose the
  ability to mark their own attendance whenever a different attached group
  happened to generate the row first. Attaching/detaching a roster still
  routes through `MeetingAttendanceGroup`/`MeetingAttendanceTitle` above
  and stays organizer-only.

  Accepts a `:roles` option (default `[:leader, :sub_leader, :coordinator]`)
  to narrow which membership roles count as "leading" the group — e.g.
  `{__MODULE__, roles: [:coordinator]}` restricts to coordinators only, for
  actions with more impact than day-to-day group management (see
  `SgAdmin.Groups.Event`'s create/update/destroy policy).

  Accepts a `:relation` option (default `:any`, meaning "leads the group
  itself or any ancestor") — `relation: :ancestor` requires a *strict*
  ancestor, excluding the group itself. Used by `Membership`'s
  `:approve`/`:reject` actions so the group's own leader can't approve their
  own suggestion. `relation/3` exposes the same self-vs-ancestor distinction
  as a plain function (returning `:self | :ancestor | :none`) for use outside
  a policy context — see `SgAdmin.Groups.Changes.EnforceMemberCreationMode`.

  For an organization-scoped `Event` or `Meeting` (`group_id: nil`,
  `organization_id` set — see `SgAdmin.Groups.Validations.ExactlyOneScope`),
  `group_id` resolves to `nil` and `leads?/4` short-circuits to `false` —
  there's no "leader of an Organization" concept in `Membership`, so
  managing these always falls through to the `ActorIsAdmin` policy bypass
  instead.

  For `Group`'s own `:create` action, resolves `parent_id` instead of `:id`
  — the new group's `:id` is freshly generated and doesn't exist in the
  database yet, so walking from it would find nothing; what actually needs
  leading is the parent it's being created under. A root group (no
  `parent_id`) always falls through to the `ActorIsAdmin` bypass, since
  there's no parent to lead. Whether a *direct* leader of that parent (as
  opposed to one of its ancestors) may actually use this is further gated by
  `GroupTypeSettings.allow_leader_subgroups?` — see
  `SgAdmin.Groups.Changes.EnforceSubgroupCreationSetting`.
  """
  use Ash.Policy.SimpleCheck
  require Ash.Query

  @max_hops 10
  @default_roles [:leader, :sub_leader, :coordinator]

  def describe(_opts), do: "actor's profile leads this group or one of its ancestors"

  def match?(actor, context, opts) do
    roles = Keyword.get(opts, :roles, @default_roles)
    include_self? = Keyword.get(opts, :relation, :any) != :ancestor

    with profile_id when not is_nil(profile_id) <- SgAdmin.Accounts.Checks.ActorProfile.id(actor) do
      context
      |> group_ids(opts)
      |> Enum.any?(&leads?(&1, profile_id, roles, @max_hops, include_self?))
    else
      _ -> false
    end
  end

  @doc """
  Whether `profile_id` leads `group_id` itself (`:self`), leads one of its
  ancestors (`:ancestor`), or neither (`:none`). Plain-function counterpart
  to `match?/3` for callers outside a policy context (e.g. `Ash.Resource.Change`)
  that need to tell "leads this exact group" apart from "leads a group above
  it", not just a combined yes/no.
  """
  def relation(group_id, profile_id, roles \\ @default_roles)
  def relation(nil, _profile_id, _roles), do: :none
  def relation(_group_id, nil, _roles), do: :none

  def relation(group_id, profile_id, roles) do
    cond do
      self_leads?(group_id, profile_id, roles) -> :self
      ancestor_leads?(group_id, profile_id, roles, @max_hops) -> :ancestor
      true -> :none
    end
  end

  defp group_ids(%{subject: %Ash.Changeset{} = changeset} = context, opts) do
    if attendance_resource?(changeset.resource) do
      meeting_id =
        Ash.Changeset.get_attribute(changeset, :meeting_id) ||
          Ash.Changeset.get_data(changeset, :meeting_id)

      profile_id =
        Ash.Changeset.get_attribute(changeset, :profile_id) ||
          Ash.Changeset.get_data(changeset, :profile_id)

      [
        group_id_via_meeting(meeting_id),
        source_group_id(changeset)
        | attached_member_group_ids(meeting_id, profile_id)
      ]
      |> Enum.reject(&is_nil/1)
      |> Enum.uniq()
    else
      [group_id(context, opts)]
    end
  end

  defp group_ids(context, opts), do: [group_id(context, opts)]

  defp attendance_resource?(resource) do
    resource |> Module.split() |> List.last() == "Attendance"
  end

  defp source_group_id(changeset) do
    case Ash.Changeset.get_data(changeset, :source_meeting_attendance_group) do
      %{group_id: group_id} -> group_id
      _ -> nil
    end
  end

  # Every group attached to `meeting_id` (via MeetingAttendanceGroup) that
  # `profile_id` is an active Membership of — not just the row's fixed
  # `source_meeting_attendance_group`, since a profile can belong to more
  # than one attached group but only one Attendance row exists for it.
  defp attached_member_group_ids(nil, _profile_id), do: []
  defp attached_member_group_ids(_meeting_id, nil), do: []

  defp attached_member_group_ids(meeting_id, profile_id) do
    attached_group_ids =
      SgAdmin.Groups.MeetingAttendanceGroup
      |> Ash.Query.filter(meeting_id == ^meeting_id)
      |> Ash.Query.select([:group_id])
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.group_id)

    SgAdmin.Groups.Membership
    |> Ash.Query.filter(
      profile_id == ^profile_id and active == true and approval_status == :approved and
        group_id in ^attached_group_ids
    )
    |> Ash.Query.select([:group_id])
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.group_id)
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
        if changeset.action_type == :create do
          # The record's own `:id` is freshly generated and doesn't exist yet
          # (self_leads?/ancestor walk would find nothing); the group being
          # led is the *parent* it's being created under.
          Ash.Changeset.get_attribute(changeset, :parent_id)
        else
          Ash.Changeset.get_attribute(changeset, :id) || Ash.Changeset.get_data(changeset, :id)
        end

      "MeetingAttendanceGroup" ->
        if changeset.action_type == :update do
          # For update (e.g., visitor_count), authorize based on the MAG's own group_id
          Ash.Changeset.get_data(changeset, :group_id)
        else
          # For create/destroy, authorize based on meeting's organizing group
          meeting_id =
            Ash.Changeset.get_attribute(changeset, :meeting_id) ||
              Ash.Changeset.get_data(changeset, :meeting_id)

          group_id_via_meeting(meeting_id)
        end

      "MeetingAttendanceTitle" ->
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

  defp leads?(nil, _profile_id, _roles, _hops_left, _include_self?), do: false
  defp leads?(_group_id, _profile_id, _roles, 0, _include_self?), do: false

  defp leads?(group_id, profile_id, roles, hops_left, include_self?) do
    if include_self? and self_leads?(group_id, profile_id, roles) do
      true
    else
      case Ash.get(SgAdmin.Groups.Group, group_id, authorize?: false) do
        {:ok, %{parent_id: parent_id}} when not is_nil(parent_id) ->
          leads?(parent_id, profile_id, roles, hops_left - 1, true)

        _ ->
          false
      end
    end
  end

  defp self_leads?(group_id, profile_id, roles) do
    SgAdmin.Groups.Group
    |> Ash.Query.filter(id == ^group_id)
    |> Ash.Query.filter(
      exists([:leader_memberships], profile_id == ^profile_id and role in ^roles)
    )
    |> Ash.exists?(authorize?: false)
  end

  defp ancestor_leads?(group_id, profile_id, roles, hops_left) do
    case Ash.get(SgAdmin.Groups.Group, group_id, authorize?: false) do
      {:ok, %{parent_id: parent_id}} when not is_nil(parent_id) ->
        leads?(parent_id, profile_id, roles, hops_left - 1, true)

      _ ->
        false
    end
  end
end
