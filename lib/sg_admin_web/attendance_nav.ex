defmodule SgAdminWeb.AttendanceNav do
  @moduledoc """
  Links and group-switcher rows of `SgAdminWeb.AttendanceLive`: the path back
  to the same screen (group-first or event-first), the network rows with their
  Listo / Incompleto / Sin marcar tag, and the rows for other groups the
  actor leads.
  """
  use SgAdminWeb, :verified_routes

  alias SgAdmin.Groups.AttendanceNetwork
  alias SgAdminWeb.Components.GroupSwitcher

  # Builds a link back to this same screen, preserving the entry style
  # (group-first vs event-first). `opts` may override `:group_id`, `:event_id`
  # and `:week`.
  def attendance_path(assigns, opts) do
    week = Keyword.get(opts, :week, assigns.week_date)
    group_id = Keyword.get(opts, :group_id, assigns.group.id)
    event_id = Keyword.get(opts, :event_id, assigns.event.id)
    week_string = Date.to_iso8601(week)

    case assigns.entry do
      :group ->
        ~p"/groups/#{group_id}/attendance?#{[event_id: event_id, week: week_string]}"

      :event ->
        params =
          if group_id == assigns.event.group_id,
            do: [week: week_string],
            else: [week: week_string, viewing_group_id: group_id]

        ~p"/events/#{event_id}/attendance?#{params}"
    end
  end

  # The network groups list of §4: each switchable group with a
  # Listo / Incompleto / Sin marcar tag, plus the `patch` path to switch to
  # it (see `SgAdminWeb.Components.GroupSwitcher`). Sibling groups use
  # `base_counts` — the per-group snapshot from `sidebar_group_counts/3`,
  # correct regardless of which group is selected — while the
  # currently-viewed group uses its live `@attendances` so its own tag
  # reflects unsaved marks immediately.
  def sidebar_rows(
        switchable,
        attendances,
        current_group_id,
        base_counts,
        leader_names,
        outer_assigns
      ) do
    live_counts =
      attendances
      |> Enum.group_by(&AttendanceNetwork.source_group_id/1)
      |> Map.new(fn {gid, atts} ->
        {gid, {length(atts), Enum.count(atts, &(&1.status == :unmarked))}}
      end)

    Enum.map(switchable, fn ag ->
      counts =
        if ag.group_id == current_group_id,
          do: Map.get(live_counts, ag.group_id, {0, 0}),
          else: Map.get(base_counts, ag.group_id, {0, 0})

      %{
        group_id: ag.group_id,
        name: ag.group.name,
        leader_name: Map.get(leader_names, ag.group_id),
        status: if(Map.get(ag, :skipped?, false), do: :skipped, else: sidebar_status(counts)),
        path: attendance_path(outer_assigns, group_id: ag.group_id),
        section: :network
      }
    end)
  end

  defp sidebar_status({total, unmarked}) when total == 0 or total == unmarked, do: :untouched

  defp sidebar_status({_total, 0}), do: :done

  defp sidebar_status(_), do: :partial

  # Rows for groups the actor leads that belong to a different
  # `GroupType`/`Event` than the one currently being viewed (see
  # `other_led_groups/2`) — no attendance status to show (they don't
  # contribute to this meeting), just a way to jump over. No `event_id`/`week`
  # in the path: the target group picks its own default event on arrival
  # (`resolve_event_and_group(:group, ...)`).
  # Always `:navigate` (full remount), regardless of the switcher's own
  # `kind` — these rows jump to a different event/entry context than
  # whatever's currently mounted (see `GroupSwitcher.row_kind/2`), and a
  # `patch` there leaves `entry` stuck on the old value, silently
  # misreading the new URL's params instead of switching.
  def other_rows(other_led_groups) do
    Enum.map(other_led_groups, fn {group, network_name} ->
      %{
        group_id: group.id,
        name: group.name,
        leader_name: nil,
        status: nil,
        path: ~p"/groups/#{group.id}/attendance",
        section: :other_types,
        kind: :navigate,
        network_name: network_name,
        type_name: group.group_type && group.group_type.name,
        type_color: GroupSwitcher.type_badge_color(group.group_type_id)
      }
    end)
  end
end
