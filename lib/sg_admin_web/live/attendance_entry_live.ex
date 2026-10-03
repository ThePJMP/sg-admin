defmodule SgAdminWeb.AttendanceEntryLive do
  @moduledoc """
  The "Tomar asistencia" nav entry (`/attendance`) — a network-level jump-off
  into capture. Resolves a group in the leader's subtree that reports a
  tracked event and redirects to `AttendanceLive` for it (with the groups
  list of `design_handoff_asistencia` §4 rendered there). Shows a friendly
  notice when there's nothing to capture.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups
  alias SgAdmin.Groups.Queries.GroupSubtree
  alias SgAdminWeb.Helpers.GroupTrackedEvents

  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user
    profile = socket.assigns.current_profile

    scope_groups =
      Groups.list_groups_led_by!(actor: actor, query: [filter: [leaders: [id: profile.id]]])

    case resolve_target(scope_groups, actor) do
      {group_id, event_id} when not is_nil(event_id) ->
        {:ok, push_navigate(socket, to: ~p"/groups/#{group_id}/attendance?event_id=#{event_id}")}

      {group_id, nil} ->
        {:ok, push_navigate(socket, to: ~p"/groups/#{group_id}/attendance")}

      nil ->
        {:ok, assign(socket, page_title: "Tomar asistencia")}
    end
  end

  defp resolve_target([], _actor), do: nil

  defp resolve_target(scope_groups, actor) do
    scope_groups
    |> GroupSubtree.groups()
    |> Enum.find_value(fn group ->
      case GroupTrackedEvents.resolve(group, actor) do
        {[_ | _] = events, _shared} ->
          event = Enum.find(events, & &1.defines_presence?) || hd(events)
          {group.id, event.id}

        _ ->
          nil
      end
    end)
  end

  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title="Tomar asistencia"
      active={:attendance}
    >
      <div class="rounded-lg border border-base-300 bg-base-100 p-8 text-center">
        <p class="text-sm text-base-content/70">
          Ningún grupo de tu red tiene un evento con seguimiento de asistencia para capturar.
        </p>
      </div>
    </Layouts.dashboard>
    """
  end
end
