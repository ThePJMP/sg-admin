defmodule SgAdmin.Groups.AttendanceNetwork do
  @moduledoc """
  The group network an actor sees while capturing attendance: which attached
  groups they can switch to, which other groups they lead, who leads each
  one, and how complete each group's capture is this week.

  Extracted from `SgAdminWeb.AttendanceLive`. Everything here takes the
  `actor` (a `SgAdmin.Accounts.User`) explicitly and returns plain data.
  """
  alias SgAdmin.Accounts.Checks.{ActorIsAdmin, ActorProfile}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup
  alias SgAdmin.Groups.EventScope
  alias SgAdmin.Groups.Queries.AncestorSharedEventByType

  # Bounds both the ancestor walk in `manages?/4` and the descendant walk in
  # `collect_trackable_descendants/5` against a corrupt or unexpectedly deep
  # `parent_id` chain.
  @max_hops 10

  @doc """
  The `MeetingAttendanceGroup` rows of `attendance_groups` the actor can
  switch to: all of them for an admin, none without a `Profile`, otherwise
  those the actor leads directly or via an ancestor.

  An organization-scoped event can have every one of its ~200+ small groups
  attached to the same meeting. Rather than asking `Ash.can?` once per
  attached group (an ancestor walk each time), the actor's own led groups
  are resolved in a single query and each attached group's `parent_id`
  chain is walked against an in-memory id -> parent_id map built from one
  org-wide projection — no per-group queries either way.
  """
  def switchable_groups(attendance_groups, organization_id, actor) do
    case manageable_scope(organization_id, actor) do
      :all -> attendance_groups
      :none -> []
      scope -> Enum.filter(attendance_groups, &manageable?(&1.group_id, scope))
    end
  end

  @doc """
  Filters `group_ids` to those the actor directly leads or leads via an
  ancestor. Admins pass through all ids unchanged.
  """
  def filter_manageable(group_ids, organization_id, actor) do
    case manageable_scope(organization_id, actor) do
      :all -> group_ids
      :none -> []
      scope -> Enum.filter(group_ids, &manageable?(&1, scope))
    end
  end

  defp manageable_scope(organization_id, actor) do
    profile_id = ActorProfile.id(actor)

    cond do
      ActorIsAdmin.match?(actor, nil, []) ->
        :all

      is_nil(profile_id) ->
        :none

      true ->
        led_group_ids =
          Groups.list_groups_led_by!(
            actor: actor,
            query: [filter: [leaders: [id: profile_id]]]
          )
          |> MapSet.new(& &1.id)

        parent_by_id =
          Groups.list_groups!(
            actor: actor,
            authorize?: false,
            query: [filter: [organization_id: organization_id]]
          )
          |> Map.new(&{&1.id, &1.parent_id})

        {led_group_ids, parent_by_id}
    end
  end

  defp manageable?(group_id, {led_group_ids, parent_by_id}),
    do: manages?(group_id, led_group_ids, parent_by_id, @max_hops)

  defp manages?(nil, _led_group_ids, _parent_by_id, _hops_left), do: false
  defp manages?(_group_id, _led_group_ids, _parent_by_id, 0), do: false

  defp manages?(group_id, led_group_ids, parent_by_id, hops_left) do
    MapSet.member?(led_group_ids, group_id) or
      manages?(Map.get(parent_by_id, group_id), led_group_ids, parent_by_id, hops_left - 1)
  end

  @doc """
  Whether the actor is a leader of `group` itself (not just of an ancestor).
  """
  def leads_directly?(group, actor) do
    case ActorProfile.id(actor) do
      nil ->
        false

      profile_id ->
        Groups.list_groups_led_by!(
          actor: actor,
          query: [filter: [id: group.id, leaders: [id: profile_id]]]
        ) != []
    end
  end

  @doc """
  Groups the actor leads directly that aren't already reachable from the
  current event's switcher — e.g. a mentor's own "Mentoría" group while
  viewing "Reunión de Grupos Pequeños". These belong to a different
  `GroupType`/`Event` entirely (see `SgAdminWeb.Helpers.GroupTrackedEvents`),
  so they'd never show up in `switchable_groups/3` no matter how long that
  list grows.

  A directly-led group with no attendance event of its own (a coordinator's
  network — a Red, a Zona) is expanded into its descendant groups that DO
  take attendance instead of being listed itself (which would be a dead
  end — see `has_trackable_event?/2`), tagged with the network's name.

  Returns `{group, network_name}` pairs; `network_name` is `nil` for a
  directly-led group shown as itself.
  """
  def other_led_groups(switchable_attendance_groups, organization_id, actor) do
    profile_id = ActorProfile.id(actor)

    if is_nil(profile_id) do
      []
    else
      already_shown = MapSet.new(switchable_attendance_groups, & &1.group_id)

      led_groups =
        Groups.list_groups_led_by!(
          actor: actor,
          query: [filter: [leaders: [id: profile_id]]],
          load: [:group_type]
        )
        |> Enum.reject(&MapSet.member?(already_shown, &1.id))

      children_by_parent_id =
        Groups.list_groups!(
          actor: actor,
          authorize?: false,
          query: [filter: [organization_id: organization_id]],
          load: [:group_type]
        )
        |> Enum.group_by(& &1.parent_id)

      led_groups
      |> Enum.flat_map(&expand_led_group(&1, actor, children_by_parent_id))
      |> Enum.reject(fn {group, _network_name} -> MapSet.member?(already_shown, group.id) end)
      |> Enum.uniq_by(fn {group, _network_name} -> group.id end)
      |> Enum.sort_by(fn {group, network_name} -> {network_name || "", group.name} end)
    end
  end

  defp expand_led_group(group, actor, children_by_parent_id) do
    if has_trackable_event?(group, actor) do
      [{group, nil}]
    else
      children_by_parent_id
      |> Map.get(group.id, [])
      |> Enum.flat_map(
        &collect_trackable_descendants(&1, actor, children_by_parent_id, group.name, @max_hops)
      )
    end
  end

  defp collect_trackable_descendants(_group, _actor, _children_by_parent_id, _network_name, 0),
    do: []

  defp collect_trackable_descendants(group, actor, children_by_parent_id, network_name, hops_left) do
    if has_trackable_event?(group, actor) do
      [{group, network_name}]
    else
      children_by_parent_id
      |> Map.get(group.id, [])
      |> Enum.flat_map(
        &collect_trackable_descendants(
          &1,
          actor,
          children_by_parent_id,
          network_name,
          hops_left - 1
        )
      )
    end
  end

  # Whether a group has any attendance-taking `Event` to offer — its own, or
  # one shared by an ancestor/org-wide event reporting to its `GroupType`
  # (same lookup `GroupTrackedEvents.resolve/2` does), without that
  # function's side effect of generating and attaching the current week's
  # `Meeting`. Filters umbrella groups a leader manages higher up the
  # hierarchy (a Red, a Zona) out of "Otros grupos que lideras" — those
  # never take attendance themselves, so listing them would just be a dead
  # end.
  defp has_trackable_event?(group, actor) do
    Groups.list_events!(
      actor: actor,
      query: [filter: [group_id: group.id, tracks_attendance?: true]]
    ) != [] or
      AncestorSharedEventByType.find_with_org_fallback(
        group.parent_id,
        group.group_type_id,
        group.organization_id
      ) != []
  end

  @doc """
  The groups attached to `meeting` (sorted by name, with `:group` loaded) and,
  as `attachable`, the organization's other groups that could still be
  attached to it.
  """
  def meeting_groups(meeting, group, actor) do
    attached =
      Groups.list_meeting_attendance_groups!(
        actor: actor,
        query: [filter: [meeting_id: meeting.id]],
        load: [:group]
      )
      |> Enum.sort_by(& &1.group.name)

    attached_group_ids = MapSet.new(attached, & &1.group_id)

    attachable =
      Groups.list_groups!(
        actor: actor,
        query: [filter: [organization_id: group.organization_id]]
      )
      |> Enum.reject(&MapSet.member?(attached_group_ids, &1.id))
      |> Enum.sort_by(& &1.name)

    %{attached: attached, attachable: attachable}
  end

  @doc """
  The attendance-tracking events `group` can capture: `event` itself, the ones
  shared with it by an ancestor or the whole organization, and its own.
  """
  def tracked_events(group, event, actor) do
    own =
      Groups.list_events!(
        actor: actor,
        query: [filter: [group_id: group.id, tracks_attendance?: true]]
      )

    shared =
      AncestorSharedEventByType.find_with_org_fallback(
        group.parent_id,
        group.group_type_id,
        group.organization_id
      )

    Enum.uniq_by([event | shared ++ own], & &1.id)
  end

  @doc """
  One leader name per group, for every group in `group_ids` at once, as
  `%{group_id => name}` — rather than each caller loading `Group.leaders` (a
  `Membership` read whose authorization the `context:` optimization can't
  reach, since it's a nested relationship load rather than a direct
  `Groups.list_group_memberships!` call — see the moduledoc note above
  `ActorManagesMembershipGroup.filter/3`).
  """
  def leader_names_by_group_id([], _actor, _managed_group_ids), do: %{}

  def leader_names_by_group_id(group_ids, actor, managed_group_ids) do
    Groups.list_group_memberships!(
      actor: actor,
      context: %{ActorManagesMembershipGroup.context_key() => managed_group_ids},
      query: [
        filter: [group_id: [in: group_ids], role: [in: [:leader, :sub_leader, :coordinator]]]
      ],
      load: [:profile]
    )
    |> Map.new(&{&1.group_id, &1.profile.name})
  end

  @doc """
  The name of `group`'s active leader, or `nil`.
  """
  def group_leader_name(group, actor, managed_group_ids) do
    Groups.list_group_memberships!(
      actor: actor,
      context: %{ActorManagesMembershipGroup.context_key() => managed_group_ids},
      query: [filter: [group_id: group.id, role: :leader, active: true]],
      load: [:profile]
    )
    |> case do
      [%{profile: %{name: name}} | _] -> name
      _ -> nil
    end
  end

  @doc """
  Per-group `%{group_id => {total, unmarked}}` counts for every group
  contributing to `event` in the week of `week_date`, taken straight from the
  stored `Meeting`s rather than from the viewing group's roster (which the
  screen deliberately narrows). Without this, a sibling group's tag would
  only reflect whatever slice of its roster rides along in the current
  group's meeting.
  """
  def sidebar_group_counts(nil, _week_date, _actor), do: %{}

  def sidebar_group_counts(event, week_date, actor) do
    Groups.list_group_meetings!(
      actor: actor,
      query: [filter: [event_id: event.id, week_date: week_date]],
      load: [attendances: [:source_meeting_attendance_group]]
    )
    |> Enum.flat_map(& &1.attendances)
    |> Enum.group_by(&source_group_id/1)
    |> Map.new(fn {gid, atts} ->
      {gid, {length(atts), Enum.count(atts, &(&1.status == :unmarked))}}
    end)
  end

  @doc """
  The id of the group whose roster an `Attendance` was generated from, or
  `nil` when it came from a title. Needs `:source_meeting_attendance_group`
  loaded.
  """
  def source_group_id(%{source_meeting_attendance_group: %{group_id: group_id}}), do: group_id
  def source_group_id(_attendance), do: nil

  @doc """
  Display name of the roster an `Attendance` was generated from — the source
  group's name, or the title's name. Needs `:source_meeting_attendance_group`
  (with `:group`) and `:source_meeting_attendance_title` (with `:title`) loaded.
  """
  def source_label(%{source_meeting_attendance_group: %{group: group}}) when not is_nil(group),
    do: group.name

  def source_label(%{source_meeting_attendance_title: %{title: title}}) when not is_nil(title),
    do: title.name

  def source_label(_attendance), do: ""

  @doc """
  The group to land on when opening `event`. A group-scoped event's default
  viewing group is its own organizing group. An organization-scoped event has
  no single "own" group — default to the first attached attendance group the
  actor manages, alphabetically, so the landing page is both deterministic and
  never exposes a group the actor cannot take attendance for. `nil` when the
  actor manages none.
  """
  def default_viewing_group(%{group_id: group_id} = event, _actor) when not is_nil(group_id),
    do: event.group

  def default_viewing_group(event, actor) do
    event
    |> EventScope.attendee_group_ids(actor)
    |> case do
      [] ->
        # No `Meeting` exists yet for this recurring event — normally
        # generated by the daily AshOban trigger, but that may not have run
        # yet (e.g. right after creating the event). Generate it on demand,
        # same as the manual "create meeting for this week" button does for
        # group-scoped events, so the first visit doesn't dead-end here.
        Groups.generate_event_meeting!(event, actor: actor)
        EventScope.attendee_group_ids(event, actor)

      group_ids ->
        group_ids
    end
    |> filter_manageable(event.organization_id, actor)
    |> groups_by_ids(actor)
  end

  defp groups_by_ids([], _actor), do: nil

  defp groups_by_ids(group_ids, actor) do
    Groups.list_groups!(
      actor: actor,
      query: [filter: [id: [in: group_ids]]],
      load: [:parent, :group_type]
    )
    |> Enum.min_by(& &1.name)
  end
end
