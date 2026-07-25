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
    group = Groups.get_group!(group_id, actor: actor, load: [:parent])

    {:ok,
     socket
     |> assign(
       group: group,
       page_title: "Asistencia — #{group.name}",
       attachable_group_id: nil
     )}
  end

  def handle_params(params, _uri, socket) do
    actor = socket.assigns.current_user
    group = socket.assigns.group

    {week_date, meeting} =
      case params["week"] do
        nil ->
          week_date = Date.beginning_of_week(Date.utc_today())
          {week_date, Groups.get_or_create_current_meeting!(group.id, actor: actor)}

        date_string ->
          week_date = date_string |> Date.from_iso8601!() |> Date.beginning_of_week()
          meeting = SgAdmin.Groups.Actions.GetOrCreateCurrentMeeting.find(group.id, week_date, nil, actor)
          {week_date, meeting}
      end

    event_schedules =
      Groups.list_events!(
        actor: actor,
        query: [filter: [group_id: group.id, is_recurring?: true, tracks_attendance?: true]],
        load: [:reporting_group_type]
      )

    socket =
      socket
      |> assign(week_date: week_date, meeting: meeting, event_schedules: event_schedules)
      |> then(fn socket ->
        if meeting do
          socket |> assign_attendances() |> assign_attendance_groups()
        else
          assign(socket, attendances: [], attendance_groups: [], attachable_groups: [])
        end
      end)

    {:noreply, socket}
  end

  def handle_event("jump_to_week", %{"week" => date_string}, socket) do
    case Date.from_iso8601(date_string) do
      {:ok, date} ->
        {:noreply,
         push_patch(socket,
           to: ~p"/groups/#{socket.assigns.group.id}/attendance?week=#{Date.to_iso8601(date)}"
         )}

      {:error, _} ->
        {:noreply, socket}
    end
  end

  def handle_event("create_meeting_for_week", _params, socket) do
    actor = socket.assigns.current_user

    meeting =
      Groups.get_or_create_current_meeting!(
        socket.assigns.group.id,
        %{week_date: socket.assigns.week_date},
        actor: actor
      )

    {:noreply,
     socket
     |> assign(meeting: meeting)
     |> assign_attendances()
     |> assign_attendance_groups()}
  end

  def handle_event(
        "create_meeting_and_attach_type",
        %{"event_schedule_id" => event_id},
        socket
      ) do
    actor = socket.assigns.current_user

    meeting =
      Groups.get_or_create_current_meeting!(
        socket.assigns.group.id,
        %{week_date: socket.assigns.week_date},
        actor: actor
      )

    event = Enum.find(socket.assigns.event_schedules, &(&1.id == event_id))

    SgAdmin.Groups.Actions.AttachDescendantGroupsByType.call(
      meeting.id,
      socket.assigns.group.id,
      event.reporting_group_type_id
    )

    {:noreply,
     socket
     |> assign(meeting: meeting)
     |> assign_attendances()
     |> assign_attendance_groups()}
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

  def handle_event("select_attachable_group", %{"group_id" => group_id}, socket) do
    {:noreply, assign(socket, attachable_group_id: presence(group_id))}
  end

  def handle_event("attach_group", %{"group_id" => group_id}, socket) when group_id != "" do
    actor = socket.assigns.current_user

    Groups.create_meeting_attendance_group!(
      %{meeting_id: socket.assigns.meeting.id, group_id: group_id},
      actor: actor
    )

    {:noreply,
     socket
     |> put_flash(:info, "Grupo adjuntado")
     |> assign(attachable_group_id: nil)
     |> assign_attendances()
     |> assign_attendance_groups()}
  end

  def handle_event("attach_group", _params, socket), do: {:noreply, socket}

  def handle_event("detach_group", %{"id" => meeting_attendance_group_id}, socket) do
    actor = socket.assigns.current_user

    socket.assigns.attendance_groups
    |> Enum.find(&(&1.id == meeting_attendance_group_id))
    |> Groups.destroy_meeting_attendance_group!(actor: actor)

    {:noreply,
     socket
     |> put_flash(:info, "Grupo desadjuntado")
     |> assign_attendance_groups()}
  end

  defp presence(""), do: nil
  defp presence(value), do: value

  defp assign_attendances(socket) do
    actor = socket.assigns.current_user
    organizer? = socket.assigns.meeting.group_id == socket.assigns.group.id

    attendances =
      Groups.list_meeting_attendances!(
        actor: actor,
        query: [filter: [meeting_id: socket.assigns.meeting.id]],
        load: [:profile, source_meeting_attendance_group: [:group], source_meeting_attendance_title: [:title]]
      )
      |> then(fn attendances ->
        if organizer? do
          attendances
        else
          Enum.filter(
            attendances,
            &(source_group_id(&1) == socket.assigns.group.id)
          )
        end
      end)
      |> Enum.sort_by(&{source_label(&1), &1.profile.name})

    assign(socket, attendances: attendances, organizer?: organizer?)
  end

  defp assign_attendance_groups(socket) do
    actor = socket.assigns.current_user

    attendance_groups =
      Groups.list_meeting_attendance_groups!(
        actor: actor,
        query: [filter: [meeting_id: socket.assigns.meeting.id]],
        load: [:group]
      )
      |> Enum.sort_by(& &1.group.name)

    attached_group_ids = MapSet.new(attendance_groups, & &1.group_id)

    attachable_groups =
      Groups.list_groups!(
        actor: actor,
        query: [filter: [organization_id: socket.assigns.group.organization_id]]
      )
      |> Enum.reject(&MapSet.member?(attached_group_ids, &1.id))
      |> Enum.sort_by(& &1.name)

    assign(socket, attendance_groups: attendance_groups, attachable_groups: attachable_groups)
  end

  defp update_attendance(socket, attendance_id, attrs) do
    actor = socket.assigns.current_user
    attendance = Enum.find(socket.assigns.attendances, &(&1.id == attendance_id))
    updated = Groups.update_attendance!(attendance, attrs, actor: actor)

    attendances =
      Enum.map(socket.assigns.attendances, fn
        %{id: ^attendance_id} ->
          %{
            updated
            | profile: attendance.profile,
              source_meeting_attendance_group: attendance.source_meeting_attendance_group,
              source_meeting_attendance_title: attendance.source_meeting_attendance_title
          }

        other ->
          other
      end)

    assign(socket, attendances: attendances)
  end

  defp source_group_id(%{source_meeting_attendance_group: %{group_id: group_id}}), do: group_id
  defp source_group_id(_attendance), do: nil

  defp source_label(%{source_meeting_attendance_group: %{group: group}}) when not is_nil(group),
    do: group.name

  defp source_label(%{source_meeting_attendance_title: %{title: title}}) when not is_nil(title),
    do: title.name

  defp source_label(_attendance), do: ""

  defp initials(name) do
    name
    |> String.split(~r/\s+/, trim: true)
    |> Enum.take(2)
    |> Enum.map(&String.first/1)
    |> Enum.join()
    |> String.upcase()
  end

  defp count_by_status(attendances, status), do: Enum.count(attendances, &(&1.status == status))

  defp grouped_attendances(attendances) do
    Enum.chunk_by(attendances, &source_label/1)
  end

  defp status_pill_class(current, target, color) do
    if current == target do
      "btn btn-sm rounded-full #{color}"
    else
      "btn btn-sm btn-outline rounded-full"
    end
  end

  def render(assigns) do
    assigns = assign(assigns, :absence_reasons, @absence_reasons)

    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title={@group.name}>
      <div class="card bg-base-100 shadow-sm max-w-3xl mx-auto">
        <div class="card-body gap-5">
          <div class="flex items-start justify-between gap-4">
            <div>
              <p class="text-xs font-semibold tracking-wide text-primary uppercase">
                Toma de asistencia
              </p>
              <h1 class="text-xl font-bold">
                {@group.name}
                <span :if={@group.parent} class="opacity-60 font-normal">· {@group.parent.name}</span>
              </h1>
              <button
                :if={@meeting && @organizer?}
                type="button"
                onclick="attached_groups_modal.showModal()"
                class="link link-hover text-xs opacity-60 mt-1"
              >
                Grupos adjuntos
              </button>
            </div>
            <div class="text-right text-sm shrink-0">
              <p class="opacity-60">Semana de la reunión</p>
              <div class="flex items-center gap-2 justify-end mt-1">
                <.link
                  patch={~p"/groups/#{@group.id}/attendance?week=#{Date.to_iso8601(Date.add(@week_date, -7))}"}
                  class="btn btn-ghost btn-xs"
                >
                  ‹
                </.link>
                <span class="font-semibold">
                  {Calendar.strftime(@week_date, "%d %b %Y")}
                </span>
                <.link
                  patch={~p"/groups/#{@group.id}/attendance?week=#{Date.to_iso8601(Date.add(@week_date, 7))}"}
                  class="btn btn-ghost btn-xs"
                >
                  ›
                </.link>
              </div>
              <form phx-change="jump_to_week" class="mt-1">
                <input type="date" name="week" value={@week_date} class="input input-xs" />
              </form>
            </div>
          </div>

          <div :if={is_nil(@meeting)} class="text-center py-10">
            <p class="opacity-60 mb-4">No hay una reunión para esta semana todavía.</p>
            <button type="button" phx-click="create_meeting_for_week" class="btn btn-primary btn-sm">
              Crear reunión para esta fecha
            </button>
            <div :if={@event_schedules != []} class="mt-3 flex flex-col items-center gap-2">
              <p class="text-xs opacity-60">o, crearla y adjuntar automáticamente:</p>
              <button
                :for={schedule <- @event_schedules}
                type="button"
                phx-click="create_meeting_and_attach_type"
                phx-value-event_schedule_id={schedule.id}
                class="btn btn-outline btn-xs"
              >
                ...y adjuntar grupos de {schedule.reporting_group_type.name}
              </button>
            </div>
          </div>

          <div :if={@meeting} class="grid grid-cols-4 gap-3">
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

          <div :if={@meeting} class="rounded-box border border-base-200 divide-y divide-base-200">
            <div :for={group_attendances <- grouped_attendances(@attendances)}>
              <h3
                :if={length(grouped_attendances(@attendances)) > 1}
                class="text-xs font-semibold uppercase opacity-60 px-4 pt-3"
              >
                {source_label(hd(group_attendances))}
              </h3>

              <ul class="divide-y divide-base-200">
                <li :for={attendance <- group_attendances} class="px-4 py-3">
                  <div class="flex items-center justify-between gap-3">
                    <div class="flex items-center gap-3">
                      <div class="avatar avatar-placeholder">
                        <div class="bg-neutral text-neutral-content rounded-full w-9">
                          <span class="text-xs">{initials(attendance.profile.name)}</span>
                        </div>
                      </div>
                      <span>{attendance.profile.name}</span>
                    </div>

                    <div class="flex gap-2">
                      <button
                        type="button"
                        phx-click="set_status"
                        phx-value-id={attendance.id}
                        phx-value-status="present"
                        class={status_pill_class(attendance.status, :present, "btn-success")}
                      >
                        Presente
                      </button>
                      <button
                        type="button"
                        phx-click="set_status"
                        phx-value-id={attendance.id}
                        phx-value-status="absent"
                        class={status_pill_class(attendance.status, :absent, "btn-error")}
                      >
                        Ausente
                      </button>
                      <button
                        type="button"
                        phx-click="set_status"
                        phx-value-id={attendance.id}
                        phx-value-status="justified"
                        class={status_pill_class(attendance.status, :justified, "btn-warning")}
                      >
                        Justificado
                      </button>
                    </div>
                  </div>

                  <div
                    :if={attendance.status == :justified}
                    class="mt-2 ml-12 flex flex-wrap gap-2 items-center bg-base-200/50 rounded-box p-2"
                  >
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
            </div>
          </div>

          <div :if={@meeting} class="grid grid-cols-2 gap-6">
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

          <div :if={@meeting} class="flex items-center justify-between text-sm">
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

      <.modal
        :if={@meeting && @organizer?}
        id="attached_groups_modal"
        title="Grupos que aportan asistencia"
      >
        <ul class="divide-y divide-base-200">
          <li
            :for={attendance_group <- @attendance_groups}
            class="py-2 flex items-center justify-between"
          >
            <span>
              {attendance_group.group.name}
              <span :if={attendance_group.group_id == @group.id} class="opacity-60 text-xs">
                (este grupo)
              </span>
            </span>
            <button
              :if={attendance_group.group_id != @group.id}
              type="button"
              phx-click="detach_group"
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
          class="flex gap-2 items-center mt-3"
        >
          <select name="group_id" phx-change="select_attachable_group" class="select select-sm flex-1">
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
    </Layouts.dashboard>
    """
  end
end
