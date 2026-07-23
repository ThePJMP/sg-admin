defmodule SgAdminWeb.AttendanceLive do
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups

  @absence_reasons [
    {:illness, "Enfermedad"},
    {:travel, "Viaje"},
    {:work_or_study, "Trabajo/Estudio"},
    {:family, "Familiar"},
    {:other, "Otro"}
  ]

  def mount(%{"id" => group_id}, _session, socket) do
    actor = socket.assigns.current_user
    group = Groups.get_activity!(group_id, actor: actor, load: [:zone])
    meeting = Groups.get_or_create_current_meeting!(group_id, actor: actor)

    attendances =
      Groups.list_meeting_attendances!(
        actor: actor,
        query: [filter: [meeting_id: meeting.id]],
        load: [membership: :profile]
      )
      |> Enum.sort_by(& &1.membership.profile.name)

    {:ok,
     assign(socket,
       group: group,
       meeting: meeting,
       attendances: attendances,
       page_title: "Asistencia — #{group.name}"
     )}
  end

  # `status`/`absence_reason` arrive as strings from phx-value-* bindings;
  # `Ash.Type.Atom` casts them to the resource's atoms on update.
  def handle_event("set_status", %{"id" => attendance_id, "status" => status}, socket) do
    attrs =
      if status == "justified" do
        %{status: status}
      else
        %{status: status, absence_reason: nil, absence_reason_note: nil}
      end

    {:noreply, update_attendance(socket, attendance_id, attrs)}
  end

  def handle_event(
        "set_absence_reason",
        %{"id" => attendance_id, "absence_reason" => reason},
        socket
      ) do
    {:noreply, update_attendance(socket, attendance_id, %{absence_reason: reason})}
  end

  def handle_event(
        "set_absence_reason_note",
        %{"id" => attendance_id, "absence_reason_note" => note},
        socket
      ) do
    {:noreply, update_attendance(socket, attendance_id, %{absence_reason_note: note})}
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

  def handle_event("adjust_visitor_count", %{"delta" => delta}, socket) do
    actor = socket.assigns.current_user
    new_count = max(socket.assigns.meeting.visitor_count + String.to_integer(delta), 0)

    meeting =
      Groups.update_meeting!(socket.assigns.meeting, %{visitor_count: new_count}, actor: actor)

    {:noreply, assign(socket, meeting: meeting)}
  end

  def handle_event("update_notes", %{"notes" => notes}, socket) do
    actor = socket.assigns.current_user
    meeting = Groups.update_meeting!(socket.assigns.meeting, %{notes: notes}, actor: actor)

    {:noreply, assign(socket, meeting: meeting)}
  end

  defp update_attendance(socket, attendance_id, attrs) do
    actor = socket.assigns.current_user
    attendance = Enum.find(socket.assigns.attendances, &(&1.id == attendance_id))
    updated = Groups.update_attendance!(attendance, attrs, actor: actor)

    attendances =
      Enum.map(socket.assigns.attendances, fn
        %{id: ^attendance_id} -> %{updated | membership: attendance.membership}
        other -> other
      end)

    assign(socket, attendances: attendances)
  end

  defp initials(name) do
    name
    |> String.split(~r/\s+/, trim: true)
    |> Enum.take(2)
    |> Enum.map(&String.first/1)
    |> Enum.join()
    |> String.upcase()
  end

  defp count_by_status(attendances, status), do: Enum.count(attendances, &(&1.status == status))

  defp status_button_class(current, target, base) do
    if current == target, do: base <> " btn-active", else: base
  end

  def render(assigns) do
    assigns = assign(assigns, :absence_reasons, @absence_reasons)

    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title={@group.name}>
      <div class="card bg-base-100 shadow-sm max-w-3xl mx-auto">
        <div class="card-body">
          <div class="flex items-start justify-between">
            <div>
              <p class="text-xs font-semibold tracking-wide text-primary uppercase">
                Toma de asistencia
              </p>
              <h1 class="text-xl font-bold">
                {@group.name} <span class="opacity-60 font-normal">· {@group.zone.name}</span>
              </h1>
            </div>
            <div class="text-right text-sm">
              <p class="opacity-60">Semana de la reunión</p>
              <p class="font-semibold">{Calendar.strftime(@meeting.week_date, "%A %d %b %Y")}</p>
            </div>
          </div>

          <div class="grid grid-cols-4 gap-3 mt-4">
            <div class="rounded-box bg-base-200 p-3">
              <p class="text-xs opacity-60">Presentes</p>
              <p class="text-lg font-bold text-success">
                {count_by_status(@attendances, :present)}
              </p>
            </div>
            <div class="rounded-box bg-base-200 p-3">
              <p class="text-xs opacity-60">Ausentes</p>
              <p class="text-lg font-bold text-error">
                {count_by_status(@attendances, :absent)}
              </p>
            </div>
            <div class="rounded-box bg-base-200 p-3">
              <p class="text-xs opacity-60">Justificados</p>
              <p class="text-lg font-bold text-warning">
                {count_by_status(@attendances, :justified)}
              </p>
            </div>
            <div class="rounded-box bg-base-200 p-3">
              <p class="text-xs opacity-60">Sin marcar</p>
              <p class="text-lg font-bold">{count_by_status(@attendances, :unmarked)}</p>
            </div>
          </div>

          <ul class="divide-y mt-4">
            <li :for={attendance <- @attendances} class="py-3">
              <div class="flex items-center justify-between gap-3">
                <div class="flex items-center gap-3">
                  <div class="avatar avatar-placeholder">
                    <div class="bg-neutral text-neutral-content rounded-full w-9">
                      <span class="text-xs">{initials(attendance.membership.profile.name)}</span>
                    </div>
                  </div>
                  <span>{attendance.membership.profile.name}</span>
                </div>

                <div class="join">
                  <button
                    type="button"
                    phx-click="set_status"
                    phx-value-id={attendance.id}
                    phx-value-status="present"
                    class={status_button_class(attendance.status, :present, "btn btn-sm join-item")}
                  >
                    Presente
                  </button>
                  <button
                    type="button"
                    phx-click="set_status"
                    phx-value-id={attendance.id}
                    phx-value-status="absent"
                    class={status_button_class(attendance.status, :absent, "btn btn-sm join-item")}
                  >
                    Ausente
                  </button>
                  <button
                    type="button"
                    phx-click="set_status"
                    phx-value-id={attendance.id}
                    phx-value-status="justified"
                    class={status_button_class(
                      attendance.status,
                      :justified,
                      "btn btn-sm join-item"
                    )}
                  >
                    Justificado
                  </button>
                </div>
              </div>

              <div :if={attendance.status == :justified} class="mt-2 ml-12 flex flex-wrap gap-2 items-center">
                <select
                  phx-change="set_absence_reason"
                  phx-value-id={attendance.id}
                  name="absence_reason"
                  class="select select-sm w-44"
                >
                  <option value="">Motivo…</option>
                  <option
                    :for={{value, label} <- @absence_reasons}
                    value={value}
                    selected={attendance.absence_reason == value}
                  >
                    {label}
                  </option>
                </select>
                <input
                  :if={attendance.absence_reason == :other}
                  type="text"
                  phx-blur="set_absence_reason_note"
                  phx-value-id={attendance.id}
                  name="absence_reason_note"
                  value={attendance.absence_reason_note}
                  placeholder="Especifica el motivo"
                  class="input input-sm flex-1 min-w-40"
                />
              </div>
            </li>
          </ul>

          <div class="grid grid-cols-2 gap-6 mt-6">
            <div>
              <label class="label" for="visitor_count">Visitas / invitados</label>
              <div class="join">
                <button
                  type="button"
                  phx-click="adjust_visitor_count"
                  phx-value-delta="-1"
                  class="btn btn-sm join-item"
                >
                  −
                </button>
                <span class="btn btn-sm join-item pointer-events-none">
                  {@meeting.visitor_count}
                </span>
                <button
                  type="button"
                  phx-click="adjust_visitor_count"
                  phx-value-delta="1"
                  class="btn btn-sm join-item"
                >
                  +
                </button>
              </div>
              <input
                type="number"
                id="visitor_count"
                name="visitor_count"
                min="0"
                value={@meeting.visitor_count}
                phx-blur="update_visitor_count"
                class="hidden"
              />
            </div>

            <div>
              <label class="label" for="notes">Notas de la reunión (opcional)</label>
              <textarea
                id="notes"
                name="notes"
                phx-blur="update_notes"
                placeholder="Ej: se compartió testimonio, próxima semana en otra casa…"
                class="textarea textarea-sm w-full"
              >{@meeting.notes}</textarea>
            </div>
          </div>

          <div class="flex items-center justify-between mt-6 text-sm">
            <p :if={count_by_status(@attendances, :unmarked) > 0} class="opacity-60">
              Faltan {count_by_status(@attendances, :unmarked)} miembro(s) por marcar
            </p>
            <p :if={count_by_status(@attendances, :unmarked) == 0} class="opacity-60">
              Todos los miembros han sido marcados
            </p>
            <.link navigate={~p"/groups/#{@group.id}/members"} class="link text-sm">
              Miembros del grupo
            </.link>
          </div>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end
end
