defmodule SgAdminWeb.AttendanceLive do
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups

  def mount(%{"id" => group_id}, _session, socket) do
    actor = socket.assigns.current_user
    group = Groups.get_activity!(group_id, actor: actor)
    meeting = Groups.get_or_create_current_meeting!(group_id, actor: actor)

    attendances =
      Groups.list_meeting_attendances!(
        actor: actor,
        query: [filter: [meeting_id: meeting.id]],
        load: [:member]
      )
      |> Enum.sort_by(& &1.member.name)

    {:ok,
     assign(socket,
       group: group,
       meeting: meeting,
       attendances: attendances,
       page_title: "Asistencia — #{group.name}"
     )}
  end

  def handle_event("toggle_present", %{"id" => attendance_id}, socket) do
    actor = socket.assigns.current_user
    attendance = Enum.find(socket.assigns.attendances, &(&1.id == attendance_id))
    new_status = if attendance.status == :present, do: :unmarked, else: :present

    updated =
      Groups.update_attendance!(attendance, %{status: new_status}, actor: actor)

    attendances =
      Enum.map(socket.assigns.attendances, fn
        %{id: ^attendance_id} -> %{updated | member: attendance.member}
        other -> other
      end)

    {:noreply, assign(socket, attendances: attendances)}
  end

  def handle_event("update_visitor_count", %{"visitor_count" => value}, socket) do
    actor = socket.assigns.current_user

    case Integer.parse(value) do
      {count, _} when count >= 0 ->
        meeting =
          Groups.update_meeting!(socket.assigns.meeting, %{visitor_count: count}, actor: actor)

        {:noreply, assign(socket, meeting: meeting)}

      _ ->
        {:noreply, socket}
    end
  end

  def render(assigns) do
    ~H"""
    <div class="max-w-lg mx-auto mt-10">
      <h1 class="text-xl font-semibold">{@group.name}</h1>
      <p class="text-sm opacity-70 mb-2">Semana del {@meeting.week_date}</p>
      <.link navigate={~p"/groups/#{@group.id}/members"} class="link text-sm">
        Miembros del grupo
      </.link>

      <ul class="divide-y">
        <li :for={attendance <- @attendances} class="flex items-center justify-between py-2">
          <span>{attendance.member.name}</span>
          <input
            type="checkbox"
            checked={attendance.status == :present}
            phx-click="toggle_present"
            phx-value-id={attendance.id}
            class="checkbox"
          />
        </li>
      </ul>

      <div class="mt-6">
        <label class="label" for="visitor_count">Visitas</label>
        <input
          type="number"
          id="visitor_count"
          name="visitor_count"
          min="0"
          value={@meeting.visitor_count}
          phx-blur="update_visitor_count"
          class="input"
        />
      </div>
    </div>
    """
  end
end
