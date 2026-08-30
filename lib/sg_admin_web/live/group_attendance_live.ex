defmodule SgAdminWeb.GroupAttendanceLive do
  @moduledoc """
  Resolves `/groups/:id/attendance` to the right attendance-taking page,
  since attendance is always taken per tracked `Event` now (see
  `AttendanceLive`, mounted at `/events/:id/attendance`):

    * one or more ancestors have active, tracked events whose
      `reporting_group_type_id` matches this group's own type (e.g. a
      mentor-discipleship group folded into the organization-wide Culto,
      possibly into more than one such event at once) → generates (or
      reuses) each event's current-week `Meeting` on demand, attaching
      this group as a `MeetingAttendanceGroup` if it isn't already
      attached. Generating early — rather than waiting for the daily
      `AshOban` trigger to fire on the event's own `weekday` — is what
      lets a leader fill in attendance ahead of the event's day, same as
      the organizing group already could for a one-off event.
    * this group's own tracked events are added to that set.
    * exactly one event overall (shared and/or own) → redirects straight
      to its attendance page.
    * no events at all → empty state.
    * two or more events overall → a picker linking to each one.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups
  alias SgAdminWeb.Helpers.GroupTrackedEvents

  def mount(%{"id" => group_id}, _session, socket) do
    actor = socket.assigns.current_user
    group = Groups.get_group!(group_id, actor: actor)

    {events, shared_event_ids} = GroupTrackedEvents.resolve(group, actor)

    case events do
      [event] ->
        {:ok, push_navigate(socket, to: attendance_path(event, group, shared_event_ids))}

      _ ->
        {:ok,
         assign(socket,
           group: group,
           tracked_events: events,
           shared_event_ids: shared_event_ids,
           page_title: "Asistencia — #{group.name}"
         )}
    end
  end

  defp attendance_path(event, group, shared_event_ids),
    do: GroupTrackedEvents.attendance_path(event, group, shared_event_ids)

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} person_preview={@person_preview} page_title={@group.name}>
      <div class="card bg-base-100 shadow-sm max-w-lg mx-auto">
        <div class="card-body gap-4">
          <h1 class="text-xl font-bold">{@group.name}</h1>

          <.link navigate={~p"/groups/#{@group.id}/dashboard"} class="link text-sm opacity-60">
            Ver panel del grupo
          </.link>

          <p :if={@tracked_events == []} class="opacity-60 text-sm py-6 text-center">
            Este grupo todavía no tiene ningún evento con seguimiento de asistencia.
          </p>

          <div :if={@tracked_events != []}>
            <p class="text-sm opacity-60 mb-2">Elige el evento para tomar asistencia:</p>
            <ul class="divide-y divide-base-200 rounded-box border border-base-200">
              <li :for={event <- @tracked_events}>
                <.link
                  navigate={attendance_path(event, @group, @shared_event_ids)}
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
