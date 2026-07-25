defmodule SgAdminWeb.GroupAttendanceLive do
  @moduledoc """
  Resolves `/groups/:id/attendance` to the right attendance-taking page,
  since attendance is always taken per tracked `Event` now (see
  `AttendanceLive`, mounted at `/events/:id/attendance`):

    * the group is attached (via `MeetingAttendanceGroup`) to another
      group's current-week meeting for one of its own tracked events (e.g. a
      mentor-discipleship group folded into the organization-wide Culto) →
      redirects to that event's attendance page.
    * exactly one tracked event of its own → redirects to its attendance page.
    * no tracked events (own or via attachment) → empty state.
    * two or more tracked events of its own → a picker linking to each one.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups
  require Ash.Query

  def mount(%{"id" => group_id}, _session, socket) do
    actor = socket.assigns.current_user
    group = Groups.get_group!(group_id, actor: actor)

    case attached_shared_event(group, actor) do
      %{id: event_id} ->
        {:ok, push_navigate(socket, to: ~p"/events/#{event_id}/attendance?viewing_group_id=#{group.id}")}

      nil ->
        tracked_events =
          Groups.list_events!(
            actor: actor,
            query: [filter: [group_id: group.id, tracks_attendance?: true]]
          )

        case tracked_events do
          [event] ->
            {:ok, push_navigate(socket, to: ~p"/events/#{event.id}/attendance")}

          _ ->
            {:ok,
             assign(socket,
               group: group,
               tracked_events: tracked_events,
               page_title: "Asistencia — #{group.name}"
             )}
        end
    end
  end

  defp attached_shared_event(group, actor) do
    week_date = Date.beginning_of_week(Date.utc_today())

    SgAdmin.Groups.MeetingAttendanceGroup
    |> Ash.Query.filter(group_id == ^group.id)
    |> Ash.Query.filter(meeting.week_date == ^week_date)
    |> Ash.Query.filter(not is_nil(meeting.event_id))
    |> Ash.Query.load(meeting: [:event])
    |> Ash.read_one!(actor: actor)
    |> case do
      nil -> nil
      %{meeting: meeting} -> meeting.event
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title={@group.name}>
      <div class="card bg-base-100 shadow-sm max-w-lg mx-auto">
        <div class="card-body gap-4">
          <h1 class="text-xl font-bold">{@group.name}</h1>

          <p :if={@tracked_events == []} class="opacity-60 text-sm py-6 text-center">
            Este grupo todavía no tiene ningún evento con seguimiento de asistencia.
          </p>

          <div :if={@tracked_events != []}>
            <p class="text-sm opacity-60 mb-2">Elige el evento para tomar asistencia:</p>
            <ul class="divide-y divide-base-200 rounded-box border border-base-200">
              <li :for={event <- @tracked_events}>
                <.link
                  navigate={~p"/events/#{event.id}/attendance"}
                  class="flex items-center justify-between px-4 py-3 hover:bg-base-200"
                >
                  {event.title || @group.name}
                </.link>
              </li>
            </ul>
          </div>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end
end
