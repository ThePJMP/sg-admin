defmodule SgAdmin.FollowUp.LeaderHealth do
  @moduledoc """
  What a supervisor sees of each leader under them: how much is waiting on that
  leader (`load`) against what they did lately (`actions_14d`), so «inactive»
  is told apart from «nothing to do».

  `load` = people to contact in the groups they lead (`AbsenceBoard`) + their
  overdue tasks + their aged cases (`CaseAging`) + groups of theirs that never
  registered attendance. Actions are the notes/calls/visits/messages they logged.

  States, by urgency:

    * `:stalled`  — load > 0 and no action in 14 days («Sin movimiento»)
    * `:busy`     — load > 0 and some action («Con pendientes»)
    * `:on_track` — nothing waiting and they were active («Al día»)
    * `:no_load`  — nothing waiting, nothing logged («Sin pendientes»; not a warning)

  The caller passes the groups the actor already leads; reads run unauthorized
  and scope only by that subtree, like `AttendanceAlerts`. The actor is left out.
  """
  require Ash.Query

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.{AbsenceBoard, CaseAging}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.Queries.GroupSubtree

  @leader_roles SgAdmin.Groups.Roles.leader_roles()
  @action_kinds [:note, :call, :visit, :message]
  @window_days 14
  @urgency %{stalled: 0, busy: 1, on_track: 2, no_load: 3}

  @doc "Leaders under `scope_groups` (the actor excluded), most urgent first."
  def for_scope([], _actor, _today), do: []

  def for_scope(scope_groups, actor, today) do
    group_ids = scope_groups |> GroupSubtree.groups() |> Enum.map(& &1.id)

    leaders =
      Groups.list_group_memberships!(
        authorize?: false,
        query: [
          filter: [group_id: [in: group_ids], active: true, role: [in: @leader_roles]]
        ],
        load: [:profile, :group]
      )
      |> Enum.reject(&(&1.profile_id == ActorProfile.id(actor)))

    if leaders == [] do
      []
    else
      build(leaders, group_ids, actor, today)
    end
  end

  defp build(leaders, group_ids, actor, today) do
    ids = leaders |> Enum.map(& &1.profile_id) |> Enum.uniq()
    leaders_of = Enum.group_by(leaders, & &1.group_id, & &1.profile_id)

    board = AbsenceBoard.build(group_ids, actor)

    contact_groups = for r <- board.rows, r.state == :needs_contact, do: r.membership.group_id
    alerts = tally(contact_groups, leaders_of)

    silent = tally(Enum.map(board.engine.silent_groups, & &1.group.id), leaders_of)
    overdue = tally_by(overdue_tasks(ids, today), & &1.assigned_to_id)
    aged = tally_by(aged_cases(ids), & &1.owner_id)
    actions = actions(ids, today)

    leaders
    |> Enum.group_by(& &1.profile_id)
    |> Enum.map(fn {id, mships} ->
      mine = Map.get(actions, id, [])
      recent = Enum.count(mine, &(Date.diff(today, &1) < @window_days))

      health = %{
        profile: hd(mships).profile,
        groups: mships |> Enum.map(& &1.group.name) |> Enum.sort(),
        alerts: Map.get(alerts, id, 0),
        silent_groups: Map.get(silent, id, 0),
        overdue_tasks: Map.get(overdue, id, 0),
        aged_cases: Map.get(aged, id, 0),
        actions_14d: recent,
        actions_prev_14d: length(mine) - recent,
        last_action_on: Enum.max(mine, Date, fn -> nil end)
      }

      load = health.alerts + health.silent_groups + health.overdue_tasks + health.aged_cases
      Map.merge(health, %{load: load, state: state(load, recent)})
    end)
    |> Enum.sort_by(&{@urgency[&1.state], &1.profile.name})
  end

  @doc "Pure classification, exposed for tests."
  def state(load, actions_14d) when load > 0 and actions_14d == 0, do: :stalled
  def state(load, _actions_14d) when load > 0, do: :busy
  def state(_load, actions_14d) when actions_14d > 0, do: :on_track
  def state(_load, _actions_14d), do: :no_load

  # group ids -> how many each of that group's leaders carries
  defp tally(group_ids, leaders_of) do
    group_ids
    |> Enum.flat_map(&Map.get(leaders_of, &1, []))
    |> Enum.frequencies()
  end

  defp tally_by(records, fun), do: records |> Enum.map(fun) |> Enum.frequencies()

  defp overdue_tasks(ids, today) do
    FollowUp.list_activities!(
      authorize?: false,
      query: [
        filter: [
          kind: :task,
          status: :pending,
          assigned_to_id: [in: ids],
          due_on: [less_than: today]
        ]
      ]
    )
  end

  defp aged_cases(ids) do
    cases =
      FollowUp.list_open_follow_up_cases!(
        authorize?: false,
        query: [filter: [owner_id: [in: ids]]]
      )

    aging = CaseAging.evaluate(cases)
    Enum.filter(cases, &aging[&1.id].aged?)
  end

  # profile_id => dates of the actions logged in the last two windows
  defp actions(ids, today) do
    FollowUp.list_activities!(
      authorize?: false,
      query: [
        filter: [
          kind: [in: @action_kinds],
          created_by_id: [in: ids],
          occurred_on: [greater_than_or_equal: Date.add(today, -2 * @window_days)]
        ]
      ]
    )
    |> Enum.group_by(& &1.created_by_id, & &1.occurred_on)
  end
end
