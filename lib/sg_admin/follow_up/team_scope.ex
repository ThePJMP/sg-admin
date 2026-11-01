defmodule SgAdmin.FollowUp.TeamScope do
  @moduledoc """
  What a route's team member covers. A `TrackTeamMember` row either covers the
  whole route (no `scope_group_id`) or one network — that group and everything
  under it. Someone serving several networks has one row per network and
  covers the union. A case is covered when its person belongs, with an active
  approved membership, to a covered group.

  Every permission that used to ask "is the actor on the team of this route?"
  asks here instead, so the rule lives in one place. Fails closed: a scope
  group that no longer exists covers nobody.
  """
  require Ash.Query

  alias SgAdmin.FollowUp.TrackTeamMember
  alias SgAdmin.Groups.{Group, Membership}
  alias SgAdmin.Groups.Queries.GroupSubtree

  @all_roles [:coordinator, :capture]

  @doc """
  `%{track_id => :all | [group_id]}` for the routes `profile_id` serves with one
  of `roles`: `:all` when some row has no scope, else the groups covered.
  """
  def coverage(profile_id, roles \\ @all_roles)
  def coverage(nil, _roles), do: %{}

  def coverage(profile_id, roles) do
    TrackTeamMember
    |> Ash.Query.filter(profile_id == ^profile_id and role in ^roles)
    |> Ash.read!(authorize?: false)
    |> Enum.group_by(& &1.track_id)
    |> Map.new(fn {track_id, rows} -> {track_id, rows_coverage(rows)} end)
  end

  defp rows_coverage(rows) do
    if Enum.any?(rows, &is_nil(&1.scope_group_id)) do
      :all
    else
      ids = Enum.map(rows, & &1.scope_group_id)

      Group
      |> Ash.Query.filter(id in ^ids)
      |> Ash.read!(authorize?: false)
      |> GroupSubtree.ids()
    end
  end

  @doc "Whether `profile_id` serves `track_id` with one of `roles` for the person `person_id`."
  def covers?(profile_id, track_id, person_id, roles \\ @all_roles) do
    case Map.get(coverage(profile_id, roles), track_id) do
      nil -> false
      :all -> true
      group_ids -> in_groups?(person_id, group_ids)
    end
  end

  @doc "Whether `person_id` has an active, approved membership in one of `group_ids`."
  def in_groups?(nil, _group_ids), do: false
  def in_groups?(_person_id, []), do: false

  def in_groups?(person_id, group_ids) do
    Membership
    |> Ash.Query.filter(
      profile_id == ^person_id and active == true and approval_status == :approved and
        group_id in ^group_ids
    )
    |> Ash.exists?(authorize?: false)
  end

  @doc "Ids of the `cases` (with `track_id`/`profile_id`) that `profile_id` coordinates."
  def coordinated_case_ids(profile_id, cases) do
    coverage = coverage(profile_id, [:coordinator])

    cases
    |> Enum.group_by(& &1.track_id)
    |> Enum.flat_map(fn {track_id, track_cases} ->
      case Map.get(coverage, track_id) do
        nil -> []
        :all -> Enum.map(track_cases, & &1.id)
        group_ids -> covered_in_groups(track_cases, group_ids)
      end
    end)
    |> MapSet.new()
  end

  defp covered_in_groups(cases, group_ids) do
    person_ids = Enum.map(cases, & &1.profile_id)

    covered =
      Membership
      |> Ash.Query.filter(
        profile_id in ^person_ids and active == true and approval_status == :approved and
          group_id in ^group_ids
      )
      |> Ash.Query.select([:profile_id])
      |> Ash.read!(authorize?: false)
      |> MapSet.new(& &1.profile_id)

    for follow_up <- cases, MapSet.member?(covered, follow_up.profile_id), do: follow_up.id
  end

  @doc "Profile ids of the `role` team members of `track_id` who cover the person `person_id`."
  def members_covering(track_id, person_id, role) do
    TrackTeamMember
    |> Ash.Query.filter(track_id == ^track_id and role == ^role)
    |> Ash.read!(authorize?: false)
    |> Enum.group_by(& &1.profile_id)
    |> Enum.filter(fn {profile_id, _rows} -> covers?(profile_id, track_id, person_id, [role]) end)
    |> Enum.map(&elem(&1, 0))
  end
end
