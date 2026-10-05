defmodule SgAdminWeb.AttendanceEntryLive do
  @moduledoc """
  The "Tomar asistencia" nav entry (`/attendance`) — a jump-off into capture.
  It only redirects when there is no ambiguity: the leader directly leads
  exactly one group that reports a tracked event, or the whole subtree has
  just one. Otherwise it lists the capturable groups so the leader picks one
  instead of landing on whichever happened to come first. Shows a friendly
  notice when there's nothing to capture.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups
  alias SgAdmin.Groups.Queries.GroupSubtree
  alias SgAdmin.Groups.TrackedEvents

  def mount(_params, _session, socket) do
    actor = socket.assigns.current_user
    profile = socket.assigns.current_profile

    scope_groups =
      Groups.list_groups_led_by!(actor: actor, query: [filter: [leaders: [id: profile.id]]])

    case resolve_targets(scope_groups, actor) do
      [target] ->
        {:ok, push_navigate(socket, to: capture_path(target))}

      targets ->
        {:ok, assign(socket, page_title: "Tomar asistencia", targets: targets)}
    end
  end

  # Capturable groups as `%{group: group, event_id: id | nil}`. The ones the
  # leader directly leads win when there is exactly one; otherwise every
  # capturable group in the subtree is offered.
  defp resolve_targets([], _actor), do: []

  defp resolve_targets(scope_groups, actor) do
    led_ids = MapSet.new(scope_groups, & &1.id)

    targets =
      scope_groups
      |> GroupSubtree.groups()
      |> Enum.flat_map(&target_for(&1, actor))

    case Enum.filter(targets, &MapSet.member?(led_ids, &1.group.id)) do
      [led] -> [led]
      _ -> targets
    end
  end

  defp target_for(group, actor) do
    case TrackedEvents.resolve(group, actor) do
      {[_ | _] = events, _shared} ->
        event = Enum.find(events, & &1.defines_presence?) || hd(events)
        [%{group: group, event_id: event.id}]

      _ ->
        []
    end
  end

  defp capture_path(%{group: group, event_id: event_id}),
    do: ~p"/groups/#{group.id}/attendance?event_id=#{event_id}"

  def render(%{targets: []} = assigns) do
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

  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title="Tomar asistencia"
      crumb="¿De qué grupo?"
      active={:attendance}
    >
      <div id="attendance-targets" class="rounded-lg border border-base-300 bg-base-100">
        <.link
          :for={target <- @targets}
          navigate={capture_path(target)}
          class="flex min-h-12 items-center justify-between gap-3 border-b border-base-200 px-4 py-3 last:border-b-0 hover:bg-base-200/50"
        >
          <span class="text-sm font-semibold">{target.group.name}</span>
          <.icon name="hero-chevron-right" class="size-4 text-base-content/50" />
        </.link>
      </div>
    </Layouts.dashboard>
    """
  end
end
