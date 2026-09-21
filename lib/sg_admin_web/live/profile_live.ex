defmodule SgAdminWeb.ProfileLive do
  @moduledoc """
  Person profile (`design_handoff_asistencia` §7): six-week attendance broken
  out per event (never blended — see `SgAdmin.Groups.PersonAttendance`), the
  leader-notes timeline (pastoral notes plus absence-reason notes from
  capture, interleaved), and a facts column. Reachable by the profile's own
  linked `User`, by leaders managing a group the profile belongs to
  (recursively), and by admins — see `Accounts.get_profile_detail` /
  `SgAdmin.Groups.Checks.ActorManagesProfileGroups`.
  """
  use SgAdminWeb, :live_view
  require Ash.Query

  alias SgAdmin.Accounts
  alias SgAdmin.Groups
  alias SgAdmin.Groups.PersonAttendance
  alias SgAdminWeb.ContactLinks
  alias SgAdminWeb.Helpers.EsDate

  def mount(%{"id" => id}, _session, socket) do
    actor = socket.assigns.current_user

    profile =
      Accounts.get_profile_detail!(id, actor: actor)
      |> Ash.load!([:user, :follow_up_owner], authorize?: false)

    {:ok,
     socket
     |> assign(
       editing: false,
       adding_note?: false,
       note_kind: :note,
       profile: profile,
       attendance: PersonAttendance.by_event(profile.id, actor),
       page_title: profile.name
     )
     |> assign_memberships()
     |> assign_assignable_leaders()
     |> assign_notes()}
  end

  def handle_event("edit", _params, socket), do: {:noreply, assign(socket, editing: true)}
  def handle_event("cancel_edit", _params, socket), do: {:noreply, assign(socket, editing: false)}

  def handle_event("toggle_note_form", _params, socket) do
    {:noreply, assign(socket, adding_note?: !socket.assigns.adding_note?, note_kind: :note)}
  end

  def handle_event("note_kind_changed", %{"kind" => kind}, socket) do
    {:noreply, assign(socket, note_kind: String.to_existing_atom(kind))}
  end

  def handle_event("add_note", %{"kind" => "task", "body" => body} = params, socket) do
    case String.trim(body) do
      "" ->
        {:noreply, socket}

      trimmed ->
        attrs = %{
          body: trimmed,
          profile_id: socket.assigns.profile.id,
          due_on: blank_to_nil(params["due_on"]),
          assigned_to_id: blank_to_nil(params["assigned_to_id"])
        }

        case Groups.add_activity_task(attrs, actor: socket.assigns.current_user) do
          {:ok, _} ->
            {:noreply,
             socket
             |> assign(adding_note?: false, note_kind: :note)
             |> put_flash(:info, "Tarea creada.")
             |> assign_notes()}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "No se pudo crear la tarea.")}
        end
    end
  end

  def handle_event("add_note", %{"kind" => kind, "body" => body}, socket) do
    case String.trim(body) do
      "" ->
        {:noreply, socket}

      trimmed ->
        attrs = %{
          kind: String.to_existing_atom(kind),
          body: trimmed,
          profile_id: socket.assigns.profile.id
        }

        Groups.log_activity!(attrs, actor: socket.assigns.current_user)

        {:noreply,
         socket
         |> assign(adding_note?: false, note_kind: :note)
         |> put_flash(:info, "Actividad registrada.")
         |> assign_notes()}
    end
  end

  def handle_event("save", params, socket) do
    actor = socket.assigns.current_user

    profile =
      Accounts.update_profile!(
        socket.assigns.profile,
        %{
          first_name: params["first_name"],
          paternal_last_name: params["paternal_last_name"],
          maternal_last_name: params["maternal_last_name"],
          phone: params["phone"],
          date_of_birth: blank_to_nil(params["date_of_birth"]),
          occupation: params["occupation"],
          address: params["address"]
        },
        actor: actor
      )

    {:noreply,
     socket
     |> put_flash(:info, "Perfil actualizado")
     |> assign(editing: false, profile: profile, page_title: profile.name)}
  end

  def handle_event("assign_follow_up_owner", %{"owner_id" => owner_id}, socket) do
    actor = socket.assigns.current_user

    case Accounts.assign_follow_up_owner(socket.assigns.profile, %{follow_up_owner_id: blank_to_nil(owner_id)},
           actor: actor
         ) do
      {:ok, profile} ->
        profile = Ash.load!(profile, [:user, :follow_up_owner], authorize?: false)

        {:noreply,
         socket
         |> put_flash(:info, "Responsable de seguimiento actualizado.")
         |> assign(profile: profile)
         |> assign_notes()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo asignar el responsable.")}
    end
  end

  # WhatsApp click-to-chat (ETAPA_9.md §5d): mismo `log-contact` que
  # `AttendanceAlertsLive`, disparado por el hook `.LogWhatsappContact`.
  def handle_event("log-contact", %{"profile" => profile_id} = params, socket) do
    kind = String.to_existing_atom(params["kind"] || "message")
    body = params["body"]

    case Groups.log_activity(%{kind: kind, profile_id: profile_id, body: body},
           actor: socket.assigns.current_user
         ) do
      {:ok, _activity} ->
        {:noreply,
         socket
         |> put_flash(:info, "Contacto registrado.")
         |> assign_notes()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo registrar el contacto.")}
    end
  end

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp first_group_name([]), do: nil
  defp first_group_name([%{group: %{name: name}} | _]), do: name

  defp assign_memberships(socket) do
    actor = socket.assigns.current_user

    memberships =
      Groups.list_group_memberships!(
        actor: actor,
        query: [filter: [profile_id: socket.assigns.profile.id]],
        load: [:group]
      )
      |> Enum.sort_by(&{!&1.active, &1.group.name})

    assign(socket, memberships: memberships)
  end

  # Candidate `assigned_to` for a task on this profile: leaders/sub-leaders/
  # coordinators of the profile's own (active) groups — always a subset the
  # actor manages too, since reaching this LiveView already requires
  # managing at least one of them (`ActorManagesProfileGroups`), so every
  # option here passes `Validations.AssignedToInScope`.
  defp assign_assignable_leaders(socket) do
    actor = socket.assigns.current_user
    group_ids = socket.assigns.memberships |> Enum.filter(& &1.active) |> Enum.map(& &1.group_id)

    leaders =
      case group_ids do
        [] ->
          []

        _ ->
          Groups.list_group_memberships!(
            actor: actor,
            query: [
              filter: [
                group_id: [in: group_ids],
                role: [in: [:leader, :sub_leader, :coordinator]],
                active: true
              ],
              load: [:profile]
            ]
          )
          |> Enum.map(& &1.profile)
          |> Enum.uniq_by(& &1.id)
          |> Enum.sort_by(& &1.name)
      end

    assign(socket, assignable_leaders: leaders)
  end

  # The leader-notes timeline: `Activity` rows for this profile (notes,
  # contacts, tasks) plus every `Attendance.absence_reason_note` written
  # during capture, interleaved and newest first. Absence notes are
  # read-only here — they're edited in capture.
  defp assign_notes(socket) do
    actor = socket.assigns.current_user
    profile_id = socket.assigns.profile.id

    authored =
      Groups.list_activities!(
        authorize?: false,
        query: [filter: [profile_id: profile_id], load: [:created_by, :assigned_to]]
      )
      |> Enum.map(fn activity ->
        %{
          at: DateTime.to_date(activity.inserted_at),
          author: activity.created_by && activity.created_by.name,
          body: activity.body,
          tag: activity_tag(activity)
        }
      end)

    absence =
      Groups.list_meeting_attendances!(
        actor: actor,
        query: [
          filter: [profile_id: profile_id, status: [in: [:absent, :justified]]],
          load: [meeting: [:event], marked_by: []]
        ]
      )
      |> Enum.reject(&blank?(&1.absence_reason_note))
      |> Enum.map(fn att ->
        %{
          at: att.meeting.week_date,
          author: att.marked_by && att.marked_by.name,
          body: att.absence_reason_note,
          tag: "Ausencia · " <> event_title(att.meeting.event)
        }
      end)

    notes = Enum.sort_by(authored ++ absence, & &1.at, {:desc, Date})
    assign(socket, notes: notes)
  end

  defp blank?(nil), do: true
  defp blank?(str), do: String.trim(str) == ""

  defp activity_tag(%{kind: :note}), do: nil
  defp activity_tag(%{kind: :call}), do: "Llamada"
  defp activity_tag(%{kind: :visit}), do: "Visita"
  defp activity_tag(%{kind: :message}), do: "Mensaje"
  defp activity_tag(%{kind: :handoff}), do: "Responsable"

  defp activity_tag(%{kind: :task, status: :done}), do: "Tarea · hecha"
  defp activity_tag(%{kind: :task, status: :cancelled}), do: "Tarea · cancelada"

  defp activity_tag(%{kind: :task} = task) do
    who = task.assigned_to && " · #{task.assigned_to.name}"
    due = task.due_on && " · vence #{EsDate.short(task.due_on)}"
    "Tarea#{who}#{due}"
  end

  defp event_title(%{title: title}) when is_binary(title) and title != "", do: title
  defp event_title(_), do: "reunión"

  defp membership_label(membership) do
    role =
      case membership.role do
        r when r in [:leader, :sub_leader, :coordinator] -> "líder"
        _ -> "miembro"
      end

    "#{membership.group.name} (#{role})"
  end

  # Attendance status over time is categorical, not a magnitude — one equal
  # cell per week coloured by status (a heatmap row), the same visual used in
  # the roster, the people index and the alerts screen. No fake bar heights.
  # Border style/width carries the status too, not just color
  # (handoff_ux_sugerencias.md #7).
  defp cell_class(:present), do: "bg-secondary"
  defp cell_class(:justified), do: "bg-[#ffe0d9] border border-dashed border-base-content/40"
  defp cell_class(:absent), do: "bg-primary border-2 border-base-content/60"
  defp cell_class(_), do: "bg-[#eae7e7] border border-dotted border-base-content/30"

  # Pads the strip to at least `n` cells, "no data" at the front.
  defp padded(statuses, n) do
    List.duplicate(:unmarked, max(0, n - length(statuses))) ++ statuses
  end

  defp ref_percent_label(nil), do: {"—", "sin eventos con seguimiento"}

  defp ref_percent_label(entry) do
    pct = if entry.percent, do: "#{entry.percent}%", else: "—"

    detail =
      if entry.meeting_count > 0 do
        "#{entry.present_count} de #{entry.meeting_count} · #{event_title(entry.event)}"
      else
        "sin datos · #{event_title(entry.event)}"
      end

    {pct, detail}
  end

  defp streak_chip(0), do: nil
  defp streak_chip(1), do: "↓ 1 semana"
  defp streak_chip(n), do: "↓ #{n} semanas"

  def render(assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title={@profile.name}
      crumb="Personas"
      active={:people}
      back={~p"/personas"}
    >
      <.link
        navigate={~p"/personas"}
        class="text-xs font-semibold text-base-content/60 hover:text-primary"
      >
        ← Todas las personas
      </.link>

      <div class="mt-3 flex flex-wrap items-start gap-4">
        <div class="flex min-w-0 flex-1 basis-[540px] flex-col gap-4">
          <%!-- attendance: headline event + per-event breakdown --%>
          <div class="rounded-lg border border-base-300 bg-base-100 p-4">
            <% {ref_pct, ref_detail} = ref_percent_label(@attendance.reference) %>
            <div class="flex items-baseline gap-3.5">
              <div class="text-[42px] font-bold leading-none -tracking-[0.02em]">{ref_pct}</div>
              <div class="text-[13px] leading-tight text-base-content/60">
                asistencia · últimas 6 semanas<br />
                <span class="text-[12px]">{ref_detail}</span>
              </div>
            </div>

            <div :if={@attendance.reference} class="mt-3.5 flex max-w-md gap-1.5">
              <div
                :for={{status, i} <- Enum.with_index(padded(@attendance.reference.statuses, 6))}
                class="flex flex-1 flex-col gap-1"
              >
                <div class={["h-9 rounded-[3px]", cell_class(status)]}></div>
                <div class="text-center text-[10px] text-base-content/50">{i + 1}</div>
              </div>
            </div>

            <div
              :if={@attendance.divergence}
              class="mt-4 rounded-[7px] bg-[#fff2ef] px-3 py-2 text-[13px] leading-snug text-[#7c1405]"
            >
              Sigue viniendo a {@attendance.divergence.kept
              |> Enum.map(&event_title(&1.event))
              |> Enum.join(" y ")}, pero dejó {@attendance.divergence.dropped
              |> Enum.map(&event_title(&1.event))
              |> Enum.join(" y ")} — puede ser horario o algo con la iglesia.
            </div>

            <div :if={length(@attendance.events) > 1} class="mt-4 border-t border-base-200 pt-3">
              <div class="mb-2 text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
                Por evento
              </div>
              <div class="flex flex-col gap-3">
                <div
                  :for={entry <- @attendance.events}
                  class="flex flex-wrap items-center gap-x-3 gap-y-1.5"
                >
                  <div class="min-w-0 basis-full truncate text-[13px] sm:flex-[0_1_180px] sm:basis-auto">
                    {event_title(entry.event)}
                    <span
                      :if={@attendance.reference && entry.event.id == @attendance.reference.event.id}
                      class="ml-1 rounded-full bg-base-300 px-1.5 py-0.5 text-[10px] font-semibold text-base-content/60"
                    >
                      referencia
                    </span>
                  </div>
                  <div class="flex flex-1 gap-[3px]">
                    <span
                      :for={status <- padded(entry.statuses, 6)}
                      class={["h-4 w-[9px] rounded-[2px]", cell_class(status)]}
                    />
                  </div>
                  <div class="w-9 flex-none text-right text-[13px] font-semibold tabular-nums">
                    {(entry.percent && "#{entry.percent}%") || "—"}
                  </div>
                  <div class="w-20 flex-none text-right text-[11px] font-semibold text-[#7c1405]">
                    {streak_chip(entry.streak)}
                  </div>
                </div>
              </div>
            </div>
          </div>

          <%!-- leader notes --%>
          <div class="rounded-lg border border-base-300 bg-base-100 p-4">
            <div class="mb-3 flex items-center justify-between gap-2">
              <div class="text-sm font-semibold">Notas del líder</div>
            </div>

            <div class="flex flex-col gap-2.5">
              <div
                :for={note <- @notes}
                class="rounded-[7px] border border-base-200 bg-base-200 px-3 py-2.5"
              >
                <p class="text-[13px] leading-relaxed">{note.body}</p>
                <p class="mt-1.5 text-[11px] text-base-content/60">
                  <span :if={note.tag} class="font-semibold text-[#7c1405]">{note.tag} · </span>
                  {note.author || "—"} · {EsDate.short(note.at)}
                </p>
              </div>

              <p :if={@notes == []} class="py-2 text-xs text-base-content/50">
                Todavía no hay notas.
              </p>

              <form
                :if={@adding_note?}
                id="add-note-form"
                phx-change="note_kind_changed"
                phx-submit="add_note"
                class="flex flex-col gap-2"
              >
                <select name="kind" class="select select-sm w-fit rounded-[7px]">
                  <option value="note" selected={@note_kind == :note}>Nota</option>
                  <option value="call" selected={@note_kind == :call}>Llamada</option>
                  <option value="visit" selected={@note_kind == :visit}>Visita</option>
                  <option value="message" selected={@note_kind == :message}>Mensaje</option>
                  <option value="task" selected={@note_kind == :task}>Tarea</option>
                </select>
                <textarea
                  name="body"
                  rows="3"
                  required
                  autofocus
                  placeholder={
                    (@note_kind == :task && "Ej: visitar, preguntar cómo sigue…") ||
                      "Ej: cambió de turno, seguir la próxima semana…"
                  }
                  class="w-full rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-2 text-[13px]"
                ></textarea>
                <div :if={@note_kind == :task} class="flex flex-wrap gap-2">
                  <input
                    type="date"
                    name="due_on"
                    class="rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-1.5 text-[13px]"
                  />
                  <select
                    name="assigned_to_id"
                    class="min-w-0 flex-1 rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-1.5 text-[13px]"
                  >
                    <option value="">Yo mismo</option>
                    <option :for={p <- @assignable_leaders} value={p.id}>{p.name}</option>
                  </select>
                </div>
                <div class="flex gap-2">
                  <button type="submit" class="btn btn-sm btn-primary rounded-[7px]">Guardar</button>
                  <button
                    type="button"
                    phx-click="toggle_note_form"
                    class="btn btn-sm btn-ghost rounded-[7px]"
                  >
                    Cancelar
                  </button>
                </div>
              </form>

              <button
                :if={!@adding_note?}
                type="button"
                phx-click="toggle_note_form"
                class="self-start rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 py-2 text-[13px] font-semibold hover:bg-base-200"
              >
                Agregar una nota
              </button>
            </div>
          </div>
        </div>

        <%!-- facts --%>
        <div class="min-w-[300px] flex-1 basis-[300px] overflow-hidden rounded-lg border border-base-300 bg-base-100">
          <div class="flex items-center justify-between gap-2 border-b border-base-200 px-4 py-3">
            <div class="text-sm font-semibold">Datos</div>
            <button :if={!@editing} phx-click="edit" class="btn btn-ghost btn-xs">Editar</button>
          </div>

          <div :if={!@editing}>
            <.fact label="Teléfono">
              <a :if={@profile.phone} href={"tel:#{@profile.phone}"} class="link link-hover">
                {@profile.phone}
              </a>
              <a
                :if={@profile.phone}
                href={
                  ContactLinks.whatsapp(@profile.phone, :first_contact, %{
                    nombre: @profile.first_name || @profile.name,
                    lider: @current_profile.name,
                    grupo: first_group_name(@memberships) || "tu grupo"
                  })
                }
                target="_blank"
                rel="noopener noreferrer"
                id={"wa-#{@profile.id}"}
                data-profile={@profile.id}
                data-body={"WhatsApp · #{ContactLinks.template(:first_contact)}"}
                phx-hook=".LogWhatsappContact"
                class="link link-hover ml-2 text-primary"
              >
                WhatsApp
              </a>
              <script :type={Phoenix.LiveView.ColocatedHook} name=".LogWhatsappContact">
                export default {
                  mounted() {
                    this.el.addEventListener("click", () => {
                      this.pushEvent("log-contact", {
                        profile: this.el.dataset.profile,
                        kind: "message",
                        body: this.el.dataset.body
                      })
                    })
                  }
                }
              </script>
              <span :if={!@profile.phone} class="text-base-content/40">—</span>
            </.fact>
            <.fact label="Cumpleaños">
              {(@profile.date_of_birth && EsDate.day_month(@profile.date_of_birth)) || "—"}
            </.fact>
            <.fact label="Ingresó">{EsDate.month_year(@profile.inserted_at)}</.fact>
            <.fact label="Ocupación">{@profile.occupation || "—"}</.fact>
            <.fact label="Domicilio">{@profile.address || "—"}</.fact>
            <.fact label="Grupos">
              <span :if={@memberships == []} class="text-base-content/40">Sin grupos</span>
              <span :for={{m, i} <- Enum.with_index(@memberships)}>
                <span :if={i > 0} class="text-base-content/40"> · </span>
                <.link navigate={~p"/groups/#{m.group_id}/dashboard"} class="link link-hover">
                  {membership_label(m)}
                </.link>
              </span>
            </.fact>
            <.fact :if={@profile.user} label="Correo">{@profile.user.email}</.fact>
            <.fact label="Responsable de seguimiento">
              <form phx-change="assign_follow_up_owner">
                <select name="owner_id" class="select select-xs w-full rounded-[7px]">
                  <option value="">Sin asignar</option>
                  <option value={@current_profile.id} selected={@profile.follow_up_owner_id == @current_profile.id}>
                    Yo mismo
                  </option>
                  <option
                    :for={p <- @assignable_leaders}
                    :if={p.id != @current_profile.id}
                    value={p.id}
                    selected={@profile.follow_up_owner_id == p.id}
                  >
                    {p.name}
                  </option>
                </select>
              </form>
            </.fact>
          </div>

          <form :if={@editing} phx-submit="save" class="p-4">
            <.input name="first_name" value={@profile.first_name} label="Nombre(s)" required />
            <.input
              name="paternal_last_name"
              value={@profile.paternal_last_name}
              label="Apellido paterno"
              required
            />
            <.input
              name="maternal_last_name"
              value={@profile.maternal_last_name}
              label="Apellido materno"
            />
            <.input
              type="date"
              name="date_of_birth"
              value={@profile.date_of_birth}
              label="Fecha de nacimiento"
            />
            <.input name="occupation" value={@profile.occupation} label="Ocupación" />
            <.input name="phone" value={@profile.phone} label="Teléfono" />
            <.input type="textarea" name="address" value={@profile.address} label="Domicilio" />
            <div class="flex gap-2 pt-2">
              <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
              <button type="button" phx-click="cancel_edit" class="btn btn-ghost btn-sm">Cancelar</button>
            </div>
          </form>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end

  attr :label, :string, required: true
  slot :inner_block, required: true

  defp fact(assigns) do
    ~H"""
    <div class="border-b border-base-200 px-4 py-3 last:border-b-0">
      <div class="text-[11px] text-base-content/60">{@label}</div>
      <div class="mt-0.5 text-[13px] leading-snug">{render_slot(@inner_block)}</div>
    </div>
    """
  end
end
