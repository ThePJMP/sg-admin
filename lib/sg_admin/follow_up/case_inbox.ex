defmodule SgAdmin.FollowUp.CaseInbox do
  @moduledoc """
  What the actor owes in the cases of every route they can see, in one list —
  so nobody has to open each route's board to find out (`ETAPA_10.md` §8).
  Derived on read, never stored, like `CaseAging`; the board's filters
  (`aging`, `unassigned`, `closure_requested`) are the way into each number.

  Per route, with at least one thing waiting:

    * `aged` — stale cases (`CaseAging`): the ones the actor owns, or every
      one for the route's coordinators and admins.
    * `unassigned` / `closure_requested` — coordinators and admins only.

  Cases parked in a `:done` / `:lost` stage are finished business and count
  for nothing — except a closure proposed from there, which still waits for
  the coordinator. Visibility comes from the `FollowUpCase` read policy, so the
  actor never sees a number about a case they can't open.
  """
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.{CaseAging, TeamScope}

  @type entry :: %{
          track: struct(),
          aged: non_neg_integer(),
          unassigned: non_neg_integer(),
          closure_requested: non_neg_integer(),
          total: pos_integer()
        }

  @doc "Routes with something waiting for `profile`, most urgent first."
  @spec for_actor(struct(), struct()) :: [entry()]
  def for_actor(actor, profile) do
    cases = open_cases(actor)

    aging = CaseAging.evaluate(cases)
    by_track = Enum.group_by(cases, & &1.track_id)

    for track <- FollowUp.list_follow_up_tracks!(actor: actor),
        entry = entry(track, Map.get(by_track, track.id, []), aging, actor, profile),
        entry.total > 0 do
      entry
    end
    |> Enum.sort_by(&{-&1.total, &1.track.position})
  end

  defp open_cases(actor), do: FollowUp.list_open_follow_up_cases!(actor: actor, load: [:stage])

  defp parked?(%{stage: %{kind: kind}}), do: kind in [:done, :lost]
  defp parked?(_), do: false

  defp entry(_track, [], _aging, _actor, _profile), do: nil

  defp entry(track, cases, aging, actor, profile) do
    # Coordinator per case: only the cases whose person the actor's scope covers.
    coordinated =
      if actor.admin,
        do: MapSet.new(cases, & &1.id),
        else: TeamScope.coordinated_case_ids(profile.id, cases)

    coordinated? = &MapSet.member?(coordinated, &1.id)
    working = Enum.reject(cases, &parked?/1)
    aged = Enum.filter(working, &aging[&1.id].aged?)

    counts = %{
      aged: Enum.count(aged, &(coordinated?.(&1) or &1.owner_id == profile.id)),
      unassigned: Enum.count(working, &(coordinated?.(&1) and is_nil(&1.owner_id))),
      closure_requested:
        Enum.count(cases, &(coordinated?.(&1) and &1.status == :closure_requested))
    }

    Map.merge(counts, %{
      track: track,
      total: counts.aged + counts.unassigned + counts.closure_requested
    })
  end
end
