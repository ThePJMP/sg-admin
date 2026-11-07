defmodule SgAdminWeb.AttendanceComponents do
  @moduledoc """
  Stateless pieces of the attendance capture screen (`SgAdminWeb.AttendanceLive`):
  the event bar, the meeting header with its week navigation and progress
  bar, the "no meeting" empty states, the roster (mobile cards + desktop
  table) and the visitors/notes footer.

  Events (`phx-click`, `phx-change`, `phx-blur`) bubble up to the parent
  LiveView — these are plain function components with no state of their own.
  """
  use SgAdminWeb, :html

  alias SgAdmin.Groups.AttendanceNetwork
  alias SgAdminWeb.Components.GroupSwitcher

  @roster_btn "min-h-9 rounded-[7px] px-3 py-1 text-sm font-semibold whitespace-nowrap"

  @doc "Event picker, week label and badges above the meeting header."
  attr :event, :map, required: true
  attr :events, :list, required: true
  attr :group, :map, required: true
  attr :week_date, Date, required: true
  attr :sidebar_groups, :list, required: true

  def event_bar(assigns) do
    ~H"""
    <div class={[
      "flex flex-wrap items-center gap-2.5 border-b border-base-200 bg-base-200 px-4 py-2.5 lg:px-[22px]",
      length(@events) <= 1 && length(@sidebar_groups) <= 1 && "max-lg:hidden"
    ]}>
      <span class="hidden text-[11px] font-semibold text-base-content/70 lg:inline">Evento</span>
      <GroupSwitcher.mobile_trigger rows={@sidebar_groups} current_group_name={@group.name} />
      <form
        :if={length(@events) > 1}
        id="pick_event_form"
        phx-change="pick_event"
        class="max-md:basis-full"
      >
        <select
          aria-label="Evento"
          name="event_id"
          class="h-11 rounded-[7px] border border-[#bab6b6] bg-base-100 px-2 text-[13px] font-semibold disabled:opacity-100 max-md:w-full lg:h-8"
        >
          <option :for={e <- @events} value={e.id} selected={e.id == @event.id}>
            {e.title || @group.name}
          </option>
        </select>
      </form>
      <span :if={length(@events) <= 1} class="hidden text-[13px] font-semibold lg:inline">
        {@event.title || @group.name}
      </span>
      <span class="hidden text-xs text-base-content/70 lg:inline">
        {event_when(@week_date, @event)}
      </span>
      <span
        :if={group_type_name(@group)}
        class="hidden rounded-full lg:inline bg-base-300 px-2 py-0.5 text-[10px] font-semibold text-base-content/70"
      >
        {group_type_name(@group)}
      </span>
      <span
        :if={@event.defines_presence?}
        class="rounded-full bg-[#fff2ef] px-2 py-0.5 text-[10px] font-semibold text-[#7c1405]"
      >
        define presencia
      </span>
    </div>
    """
  end

  @doc "Group title, week navigation and the capture progress bar."
  attr :event, :map, required: true
  attr :group, :map, required: true
  attr :meeting, :map, default: nil
  attr :current_mag, :map, default: nil
  attr :attendances, :list, required: true
  attr :week_date, Date, required: true
  attr :organizer?, :boolean, default: false
  attr :prev_week_path, :string, required: true
  attr :next_week_path, :string, required: true

  def meeting_header(assigns) do
    ~H"""
    <div class="flex flex-col gap-x-5 gap-y-3 border-b border-base-300 px-4 py-3 lg:flex-row lg:flex-wrap lg:items-center lg:justify-between lg:px-[22px]">
      <div class="order-2 flex min-w-0 flex-1 flex-col gap-2 lg:order-none lg:basis-56">
        <div class="min-w-0">
          <p class="hidden text-[17px] font-bold lg:block">{group_label(@group)}</p>
          <p class="mt-px text-xs text-base-content/70">
            <span :if={@meeting && @current_mag && not @current_mag.skipped?}>
              {count_marked(@attendances)} de {length(@attendances)} marcados
              <span class="hidden lg:inline">·</span>
            </span>
            <span class="hidden lg:inline">{event_when(@week_date, @event)}</span>
          </p>
        </div>
      </div>
      <div class="order-1 flex flex-none flex-wrap items-center justify-between gap-2 lg:order-none lg:justify-start">
        <.link
          patch={@prev_week_path}
          class="btn btn-ghost btn-sm lg:btn-xs"
        >
          ‹
        </.link>
        <span class="text-sm font-semibold tabular-nums lg:text-xs">
          {Calendar.strftime(event_date(@week_date, @event), "%d %b %Y")}
        </span>
        <.link
          patch={@next_week_path}
          class="btn btn-ghost btn-sm lg:btn-xs"
        >
          ›
        </.link>
        <button
          :if={@meeting && @organizer?}
          type="button"
          onclick="attached_groups_modal.showModal()"
          class="btn btn-ghost btn-sm"
        >
          Grupos adjuntos
        </button>
      </div>
    </div>

    <div
      :if={@meeting && @current_mag && not @current_mag.skipped?}
      class="h-[3px] w-full bg-base-200"
    >
      <div class="h-full bg-primary transition-all" style={"width:#{marked_pct(@attendances)}%"}>
      </div>
    </div>
    """
  end

  @doc """
  Sticky bottom bar: «Todos presentes» plus a «⋯» menu with the actions used
  less often (panel, manage the group, no meeting this week), plus a visible «+ persona» link.
  On phones it sits right above the bottom nav.
  """
  attr :group, :map, required: true
  attr :meeting, :map, default: nil
  attr :current_mag, :map, default: nil
  attr :attendances, :list, required: true

  def action_dock(assigns) do
    ~H"""
    <div
      :if={@meeting && @current_mag && not @current_mag.skipped?}
      id="attendance-dock"
      class="sticky z-30 mt-auto flex items-center gap-2 border-t border-base-300 bg-base-200 px-4 py-2.5 max-lg:bottom-[calc(56px+env(safe-area-inset-bottom))] lg:bottom-0 lg:px-[22px]"
    >
      <button
        :if={count_by_status(@attendances, :unmarked) > 0}
        type="button"
        phx-click="mark_all_present"
        class="btn btn-primary min-h-11 flex-1 whitespace-nowrap rounded-[9px] text-[15px] lg:flex-none lg:px-8"
      >
        Todos presentes
      </button>
      <span :if={count_by_status(@attendances, :unmarked) == 0} class="flex-1 text-sm font-semibold">
        Todos marcados ✓
      </span>
      <.link
        navigate={~p"/groups/#{@group.id}/members?add=1"}
        class="btn btn-outline min-h-11 shrink-0 whitespace-nowrap rounded-[9px] px-3 text-[15px]"
      >
        + <span class="max-sm:hidden">Añadir </span>persona
      </.link>
      <details
        id="attendance-menu"
        class="dropdown dropdown-top dropdown-end"
        phx-click-away={JS.remove_attribute("open", to: "#attendance-menu")}
      >
        <summary
          aria-label="Más opciones"
          class="btn btn-ghost size-11 min-h-11 rounded-[9px] border border-base-300 p-0 text-xl"
        >
          ⋯
        </summary>
        <ul class="dropdown-content menu z-40 mb-2 w-72 rounded-box border border-base-300 bg-base-100 p-1 shadow-lg">
          <li>
            <.link navigate={~p"/groups/#{@group.id}/dashboard"} class="min-h-12">
              <span>
                Panel del grupo
                <span class="block text-xs font-normal text-base-content/70">
                  Asistencia y personas en alerta
                </span>
              </span>
            </.link>
          </li>
          <li>
            <.link navigate={~p"/groups/#{@group.id}/members"} class="min-h-12">
              <span>
                Gestionar el grupo
                <span class="block text-xs font-normal text-base-content/70">
                  Agregar, sacar, cambiar líder
                </span>
              </span>
            </.link>
          </li>
          <li>
            <button type="button" phx-click="skip_meeting" class="min-h-12">
              No hubo reunión esta semana
            </button>
          </li>
        </ul>
      </details>
    </div>
    """
  end

  @doc "What to show instead of the roster when the week has no usable meeting."
  attr :event, :map, required: true
  attr :meeting, :map, default: nil
  attr :current_mag, :map, default: nil
  attr :current_profile, :map, required: true

  def meeting_states(assigns) do
    ~H"""
    <div :if={@meeting && @current_mag && @current_mag.skipped?} class="p-10 text-center">
      <p class="text-sm font-semibold">No hubo reunión esta semana</p>
      <p class="mt-1 text-xs text-base-content/70">
        No se cuenta como pendiente para nadie del grupo.
      </p>
      <button
        type="button"
        phx-click="restore_meeting"
        class="btn btn-sm btn-ghost mt-3 rounded-[7px]"
      >
        Deshacer
      </button>
    </div>

    <div :if={is_nil(@meeting) && @event.group_id} class="p-10 text-center">
      <p class="mb-4 text-sm text-base-content/70">
        No hay una reunión para esta semana todavía.
      </p>
      <button type="button" phx-click="create_meeting_for_week" class="btn btn-primary btn-sm">
        Crear reunión para esta fecha
      </button>
    </div>

    <div
      :if={is_nil(@meeting) && is_nil(@event.group_id) && !@current_profile.admin}
      class="p-10 text-center text-sm text-base-content/70"
    >
      Esta reunión combina varios grupos de la organización y se genera automáticamente cada
      semana. Si falta la de esta fecha, contacta a un administrador.
    </div>

    <div
      :if={is_nil(@meeting) && is_nil(@event.group_id) && @current_profile.admin}
      class="p-10 text-center"
    >
      <p class="mb-4 text-sm text-base-content/70">
        Esta reunión combina varios grupos y no se generó para esta fecha (por ejemplo, si el
        servidor no estaba activo esa semana).
      </p>
      <button type="button" phx-click="create_meeting_for_week" class="btn btn-primary btn-sm">
        Generar reunión para esta fecha
      </button>
    </div>
    """
  end

  @doc "Mobile cards and desktop table of the meeting's attendances."
  attr :attendances, :list, required: true
  attr :member_history, :map, required: true
  attr :absence_reasons, :list, required: true
  attr :meeting, :map, default: nil
  attr :current_mag, :map, default: nil

  def roster(assigns) do
    ~H"""
    <%!-- Mobile roster: one card per member, two taps max (§4). Marks
         persist on tap; "Ausente" opens the reason bottom sheet. --%>
    <div
      :if={@meeting && @current_mag && not @current_mag.skipped?}
      id="roster-mobile"
      class="flex flex-col xl:hidden"
    >
      <%= for group_attendances <- grouped_attendances(@attendances) do %>
        <div
          :if={length(grouped_attendances(@attendances)) > 1}
          class="border-b border-base-200 bg-base-200/60 px-4 py-1.5 text-[11px] font-semibold uppercase tracking-wide text-base-content/70"
        >
          {AttendanceNetwork.source_label(hd(group_attendances))}
        </div>
        <div
          :for={attendance <- group_attendances}
          class="flex flex-col gap-2 border-b border-base-200 px-4 py-3"
        >
          <div class="flex items-start justify-between gap-2.5">
            <div class="min-w-0 flex-1 pt-0.5">
              <.link
                navigate={~p"/profiles/#{attendance.profile.id}"}
                class="block text-[15px] font-semibold leading-tight underline decoration-base-content/30 decoration-dotted underline-offset-4 hover:text-primary"
              >
                {attendance.profile.name}
              </.link>
              <div
                :if={member_meta(attendance, @member_history)}
                class="mt-0.5 text-xs leading-snug text-base-content/70"
              >
                {member_meta(attendance, @member_history)}
              </div>
            </div>
            <div class="flex flex-none gap-1">
              <button
                type="button"
                phx-click="set_status"
                phx-value-id={attendance.id}
                phx-value-status="present"
                class={[
                  roster_btn_class(attendance.status, :present),
                  "min-h-11 min-w-[80px] text-center"
                ]}
              >
                {if attendance.status == :present, do: "✓ "}Presente
              </button>
              <button
                type="button"
                phx-click="set_status"
                phx-value-id={attendance.id}
                phx-value-status="absent"
                class={[
                  roster_btn_class(attendance.status, :absent),
                  "min-h-11 min-w-[80px] text-center"
                ]}
              >
                {if attendance.status in [:absent, :justified], do: "✗ "}Ausente
              </button>
            </div>
          </div>
          <button
            :if={attendance.status in [:absent, :justified]}
            type="button"
            phx-click="open_reason_sheet"
            phx-value-id={attendance.id}
            class="flex items-center gap-2 self-start text-sm text-error"
          >
            <span :if={attendance.status == :justified} class="font-bold">
              Justificada · {reason_name(attendance)}
            </span>
            <span :if={attendance.status == :absent} class="font-bold">Sin motivo — ausente</span>
            <span class="text-primary underline underline-offset-2">cambiar</span>
          </button>
        </div>
      <% end %>
      <p :if={@attendances == []} class="p-8 text-center text-sm text-base-content/70">
        Esta reunión todavía no tiene miembros en la lista.
      </p>
    </div>

    <div
      :if={@meeting && @current_mag && not @current_mag.skipped?}
      id="roster"
      class="hidden overflow-x-auto xl:block"
    >
      <table class="w-full min-w-[680px] text-[13px]">
        <thead>
          <tr class="text-[11px] font-semibold text-base-content/70 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-2.5 [&>th]:py-2.5 [&>th:first-child]:pl-4 lg:[&>th:first-child]:pl-[22px]">
            <th class="text-left">Miembro</th>
            <th class="text-left">Últimas 6</th>
            <th class="text-right">%</th>
            <th class="text-left">Asistencia</th>
            <th class="text-left">Motivo</th>
          </tr>
        </thead>
        <tbody>
          <%= for group_attendances <- grouped_attendances(@attendances) do %>
            <tr :if={length(grouped_attendances(@attendances)) > 1}>
              <td
                colspan="5"
                class="border-b border-base-200 bg-base-200/60 px-4 py-1.5 text-[11px] font-semibold uppercase tracking-wide text-base-content/70 lg:px-[22px]"
              >
                {AttendanceNetwork.source_label(hd(group_attendances))}
              </td>
            </tr>
            <tr
              :for={attendance <- group_attendances}
              class="[&>td]:border-b [&>td]:border-base-200 [&>td]:px-2.5 [&>td]:py-2.5 [&>td:first-child]:pl-4 lg:[&>td:first-child]:pl-[22px]"
            >
              <td>
                <.link
                  navigate={~p"/profiles/#{attendance.profile.id}"}
                  class="font-semibold underline decoration-base-content/30 decoration-dotted underline-offset-4 hover:text-primary"
                >
                  {attendance.profile.name}
                </.link>
                <div
                  :if={member_meta(attendance, @member_history)}
                  class="text-xs text-base-content/70"
                >
                  {member_meta(attendance, @member_history)}
                </div>
              </td>
              <td>
                <div class="flex gap-[3px]">
                  <span
                    :for={status <- history_strip(@member_history[attendance.profile.id])}
                    class={["h-4 w-[9px] rounded-[2px]", history_dot_class(status)]}
                  />
                </div>
              </td>
              <td class="text-right font-semibold tabular-nums">
                {history_percent_or_dash(@member_history[attendance.profile.id])}
              </td>
              <td>
                <div class="flex gap-1.5">
                  <button
                    type="button"
                    phx-click="set_status"
                    phx-value-id={attendance.id}
                    phx-value-status="present"
                    class={roster_btn_class(attendance.status, :present)}
                  >
                    {if attendance.status == :present, do: "✓ "}Presente
                  </button>
                  <button
                    type="button"
                    phx-click="set_status"
                    phx-value-id={attendance.id}
                    phx-value-status="absent"
                    class={roster_btn_class(attendance.status, :absent)}
                  >
                    {if attendance.status in [:absent, :justified], do: "✗ "}Ausente
                  </button>
                </div>
              </td>
              <td>
                <form
                  :if={attendance.status in [:absent, :justified]}
                  id={"reason_form_#{attendance.id}"}
                  phx-change="set_absence_reason"
                  class="flex flex-col gap-1"
                >
                  <input type="hidden" name="attendance_id" value={attendance.id} />
                  <select
                    aria-label="Motivo de ausencia"
                    name="reason"
                    class="h-8 max-w-[186px] rounded-[7px] border border-[#bab6b6] bg-base-100 px-2 text-[13px]"
                  >
                    <option value="" selected={is_nil(attendance.absence_reason_id)}>
                      Sin motivo — ausente
                    </option>
                    <option
                      :for={{value, label} <- @absence_reasons}
                      value={value}
                      selected={attendance.absence_reason_id == value}
                    >
                      {label}
                    </option>
                  </select>
                  <input
                    type="text"
                    phx-blur="set_absence_reason_note"
                    phx-value-id={attendance.id}
                    name="value"
                    value={attendance.absence_reason_note}
                    placeholder="Detalle (opcional)"
                    class="h-8 max-w-[186px] rounded-[7px] border border-base-300 bg-base-100 px-2 text-[13px]"
                  />
                </form>
                <span
                  :if={attendance.status not in [:absent, :justified]}
                  class="text-xs text-base-content/70"
                >
                  —
                </span>
              </td>
            </tr>
          <% end %>
        </tbody>
      </table>
      <p :if={@attendances == []} class="p-8 text-center text-sm text-base-content/70">
        Esta reunión todavía no tiene miembros en la lista.
      </p>
    </div>
    """
  end

  @doc "«Visitas» stepper always visible plus a «Notas» toggle for the notes field and save hint. Sits above the roster so it never scrolls away."
  attr :event, :map, required: true
  attr :meeting, :map, default: nil
  attr :current_mag, :map, default: nil
  attr :attendances, :list, required: true

  def meeting_footer(assigns) do
    ~H"""
    <div :if={@meeting} id="meeting-extras" class="border-b border-base-300 bg-base-200">
      <div class="flex min-h-12 items-center justify-between gap-3 px-4 py-1.5 lg:px-[22px]">
        <div :if={@current_mag && @event.allow_visitors?} class="flex items-center gap-2.5">
          <span class="text-[13px] font-semibold">Visitas</span>
          <div class="flex items-center overflow-hidden rounded-[7px] border border-[#bab6b6] bg-base-100">
            <button
              type="button"
              phx-click="adjust_visitor_count"
              phx-value-delta="-1"
              aria-label="Menos visitas"
              class="h-9 w-9 border-r border-base-300 text-base"
            >
              −
            </button>
            <span class="w-10 text-center text-[15px] font-semibold tabular-nums">
              {@current_mag.visitor_count}
            </span>
            <button
              type="button"
              phx-click="adjust_visitor_count"
              phx-value-delta="1"
              aria-label="Más visitas"
              class="h-9 w-9 border-l border-base-300 text-base"
            >
              +
            </button>
          </div>
          <input
            type="number"
            id="visitor_count"
            name="value"
            min="0"
            value={@current_mag.visitor_count}
            phx-blur="update_visitor_count"
            class="hidden"
          />
        </div>
        <button
          type="button"
          phx-click={JS.toggle(to: "#notes-row")}
          class="btn btn-sm btn-ghost ml-auto min-h-9 rounded-[7px] border border-base-300"
        >
          📝 Notas<span :if={@meeting.notes not in [nil, ""]}> ·</span>
        </button>
      </div>
      <div
        id="notes-row"
        class={[
          "flex-col gap-1.5 px-4 pb-3 lg:px-[22px]",
          if(@meeting.notes in [nil, ""], do: "hidden", else: "flex")
        ]}
      >
        <textarea
          id="notes"
          name="value"
          rows="4"
          phx-blur="update_notes"
          placeholder="Notas de la reunión: temas, peticiones de oración, acuerdos… (opcional)"
          class="min-h-24 w-full resize-y rounded-[7px] border border-base-300 bg-base-100 p-2.5 text-[14px] leading-snug"
        >{@meeting.notes}</textarea>
        <p class="text-xs leading-normal text-base-content/70">{save_hint(@attendances)}</p>
      </div>
    </div>
    """
  end

  @doc """
  Reason bottom sheet (§4, mobile). Picking a reason justifies the absence;
  "No sé por qué" keeps it as a plain absence. Renders nothing when
  `attendance` is `nil`. `pick_reason` and `close_reason_sheet` go to the
  parent LiveView.
  """
  attr :attendance, :map, default: nil
  attr :absence_reasons, :list, required: true

  def reason_sheet(assigns) do
    ~H"""
    <div :if={@attendance} class="fixed inset-0 z-50 xl:hidden">
      <button
        type="button"
        phx-click="close_reason_sheet"
        aria-label="Cerrar"
        class="absolute inset-0 bg-black/45"
      ></button>
      <div class="absolute inset-x-0 bottom-0 border-t-2 border-base-content bg-base-100 p-4 pb-[calc(1rem+env(safe-area-inset-bottom))]">
        <div class="text-[19px] font-bold">
          ¿Sabes por qué faltó {@attendance.profile.name |> String.split() |> hd()}?
        </div>
        <p class="mb-3.5 mt-1 text-[13px] leading-snug text-base-content/70">
          Con un motivo la falta queda como justificada. Sin motivo, cuenta como ausencia.
        </p>
        <div class="flex flex-wrap gap-2">
          <button
            :for={{value, label} <- @absence_reasons}
            type="button"
            phx-click="pick_reason"
            phx-value-id={@attendance.id}
            phx-value-reason={value}
            class={[
              "min-h-11 rounded-[7px] border px-3.5 text-[13px] font-bold",
              (@attendance.absence_reason_id == value &&
                 "border-[#ffc4b8] bg-[#fff2ef] text-[#7c1405]") ||
                "border-base-300 bg-base-100"
            ]}
          >
            {label}
          </button>
        </div>
        <div class="mt-3.5 flex items-center justify-between gap-3 border-t border-base-200 pt-3.5">
          <button
            type="button"
            phx-click="pick_reason"
            phx-value-id={@attendance.id}
            phx-value-reason=""
            class="text-sm font-bold text-primary"
          >
            No sé por qué
          </button>
          <span class="text-xs text-base-content/70">Se guarda como ausente</span>
        </div>
      </div>
    </div>
    """
  end

  @doc "`\"Group · Parent\"` label used for the screen's crumb and titles."
  def group_label(group) do
    if group.parent, do: "#{group.name} · #{group.parent.name}", else: group.name
  end

  @doc "Share of `attendances` already marked, as an integer percentage."
  def marked_pct([]), do: 0

  def marked_pct(attendances) do
    marked = Enum.count(attendances, &(&1.status != :unmarked))
    round(marked / length(attendances) * 100)
  end

  defp count_by_status(attendances, status), do: Enum.count(attendances, &(&1.status == status))

  defp event_date(week_date, %{weekday: weekday}) when is_integer(weekday) do
    Date.add(week_date, weekday - 1)
  end

  defp event_date(week_date, _event), do: week_date

  # Human-readable "when" line for the event's occurrence this week.
  defp event_when(week_date, event) do
    date = Calendar.strftime(event_date(week_date, event), "%d %b %Y")

    case event do
      %{time: %Time{} = time} -> "#{date} · #{Calendar.strftime(time, "%H:%M")}"
      _ -> date
    end
  end

  defp group_type_name(%{group_type: %{name: name}}), do: name

  defp group_type_name(_group), do: nil

  # Always six cells, oldest → newest, padded with "no data" at the front so
  # the strip reads consistently even for a member with < 6 weeks of history.
  defp history_strip(%{statuses: statuses}) do
    last6 = Enum.take(statuses, -6)
    List.duplicate(:unmarked, max(0, 6 - length(last6))) ++ last6
  end

  defp history_strip(_), do: List.duplicate(:unmarked, 6)

  # Border style/width carries the status too, not just background color
  # (handoff_ux_sugerencias.md #7) — present is the unmarked-exception
  # baseline (solid fill, no border); absent/justified/sin marcar each get a
  # distinct stroke so they're still told apart without relying on hue.
  defp history_dot_class(:present), do: "bg-success"

  defp history_dot_class(:justified),
    do: "bg-warning border border-dashed border-base-content/40"

  defp history_dot_class(:absent), do: "bg-error border-2 border-base-content/60"

  defp history_dot_class(_unmarked),
    do: "bg-[#eae7e7] border border-dotted border-base-content/30"

  defp history_percent(%{percent: nil}), do: "—"

  defp history_percent(%{percent: percent}), do: "#{round(percent)}%"

  defp grouped_attendances(attendances) do
    Enum.chunk_by(attendances, &AttendanceNetwork.source_label/1)
  end

  # Same status tokens as the history dots: success / error / warning.
  defp roster_btn_class(:present, :present),
    do: @roster_btn <> " border border-success bg-success text-success-content"

  defp roster_btn_class(_status, :present),
    do: @roster_btn <> " border border-base-300 bg-base-100 text-base-content/70"

  defp roster_btn_class(:absent, :absent),
    do: @roster_btn <> " border border-error bg-error text-error-content"

  defp roster_btn_class(:justified, :absent),
    do: @roster_btn <> " border border-warning bg-warning text-warning-content"

  defp roster_btn_class(_status, :absent),
    do: @roster_btn <> " border border-base-300 bg-base-100 text-base-content/70"

  defp count_marked(attendances),
    do: Enum.count(attendances, &(&1.status in [:present, :absent, :justified]))

  defp reason_name(%{reason: %{name: name}}), do: name

  defp reason_name(_), do: "Otro"

  defp history_percent_or_dash(nil), do: "—"

  defp history_percent_or_dash(history), do: history_percent(history)

  defp member_meta(attendance, member_history) do
    case member_history[attendance.profile.id] do
      %{membership: %{kind: :guest, inserted_at: %{} = at}} ->
        "Invitado desde #{at.year}"

      %{membership: %{role: role}} when role in [:leader, :coordinator] ->
        "Líder del grupo"

      %{membership: %{inserted_at: %{} = at}} ->
        "Miembro desde #{at.year}"

      _ ->
        nil
    end
  end

  defp save_hint(attendances) do
    if count_by_status(attendances, :unmarked) == 0 do
      "Editable hasta la semana siguiente. Queda registrado quién marcó y cuándo."
    else
      "Se guarda al instante; los que faltan quedan sin marcar y siguen apareciendo como pendientes."
    end
  end
end
