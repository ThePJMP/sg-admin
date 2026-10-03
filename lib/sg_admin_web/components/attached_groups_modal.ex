defmodule SgAdminWeb.Components.AttachedGroupsModal do
  @moduledoc """
  "Grupos que aportan asistencia" dialog of `SgAdminWeb.AttendanceLive`: lists
  the groups attached to the meeting and lets the organizer attach or detach
  one. Owns the selected-candidate state and the two writes; once one
  succeeds it tells the parent LiveView (`{:attached_groups_changed, :attached | :detached}`)
  so it can reload the roster and flash.

  The dialog is opened from the meeting header with
  `onclick="attached_groups_modal.showModal()"`, so the `<dialog>` id is part
  of the contract.
  """
  use SgAdminWeb, :live_component

  alias SgAdmin.Groups

  @impl true
  def mount(socket), do: {:ok, assign(socket, attachable_group_id: nil)}

  @impl true
  def render(assigns) do
    ~H"""
    <div id={@id}>
      <.modal id="attached_groups_modal" title="Grupos que aportan asistencia">
        <ul class="divide-y divide-base-200">
          <li
            :for={attendance_group <- @attendance_groups}
            class="py-2 flex items-center justify-between"
          >
            <span>
              {attendance_group.group.name}
              <span :if={attendance_group.group_id == @group.id} class="opacity-70 text-xs">
                (este grupo)
              </span>
            </span>
            <button
              :if={attendance_group.group_id != @group.id}
              type="button"
              phx-click="detach_group"
              phx-target={@myself}
              phx-value-id={attendance_group.id}
              data-confirm={"¿Quitar a #{attendance_group.group.name} de esta reunión?"}
              class="btn btn-ghost btn-xs text-error"
            >
              Quitar
            </button>
          </li>
        </ul>

        <form
          :if={@attachable_groups != []}
          phx-submit="attach_group"
          phx-target={@myself}
          class="flex gap-2 items-center mt-3"
        >
          <select
            aria-label="Grupo"
            name="group_id"
            phx-change="select_attachable_group"
            phx-target={@myself}
            class="select select-sm flex-1"
          >
            <option value="">Selecciona un grupo…</option>
            <option :for={candidate <- @attachable_groups} value={candidate.id}>
              {candidate.name}
            </option>
          </select>
          <button type="submit" class="btn btn-primary btn-sm" disabled={is_nil(@attachable_group_id)}>
            Adjuntar
          </button>
        </form>
      </.modal>
    </div>
    """
  end

  @impl true
  def handle_event("select_attachable_group", %{"group_id" => group_id}, socket) do
    {:noreply, assign(socket, attachable_group_id: presence(group_id))}
  end

  def handle_event("attach_group", %{"group_id" => group_id}, socket) when group_id != "" do
    Groups.create_meeting_attendance_group!(
      %{meeting_id: socket.assigns.meeting.id, group_id: group_id},
      actor: socket.assigns.current_user
    )

    send(self(), {:attached_groups_changed, :attached})

    {:noreply, assign(socket, attachable_group_id: nil)}
  end

  def handle_event("attach_group", _params, socket), do: {:noreply, socket}

  def handle_event("detach_group", %{"id" => meeting_attendance_group_id}, socket) do
    socket.assigns.attendance_groups
    |> Enum.find(&(&1.id == meeting_attendance_group_id))
    |> Groups.destroy_meeting_attendance_group!(actor: socket.assigns.current_user)

    send(self(), {:attached_groups_changed, :detached})

    {:noreply, socket}
  end

  defp presence(""), do: nil
  defp presence(value), do: value
end
