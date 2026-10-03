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
  alias SgAdmin.FollowUp
  alias SgAdmin.Groups
  alias SgAdmin.Groups.PersonAttendance
  alias SgAdminWeb.ContactLinks
  alias SgAdminWeb.Helpers.EsDate

  def mount(%{"id" => id}, _session, socket) do
    actor = socket.assigns.current_user

    profile =
      Accounts.get_profile_detail!(id, actor: actor)
      |> Ash.load!([:user, :follow_up_owner, household: [:members]],
        authorize?: false
      )

    {:ok,
     socket
     |> assign(
       editing: false,
       adding_note?: false,
       adding_household?: false,
       note_kind: :note,
       profile: profile,
       attendance: PersonAttendance.by_event(profile.id, actor),
       page_title: profile.name
     )
     |> assign_memberships()
     |> assign_assignable_leaders()
     |> assign_follow_up_cases()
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
          assigned_to_id: blank_to_nil(params["assigned_to_id"]),
          participant_ids: params["participant_ids"] || []
        }

        case FollowUp.add_activity_task(attrs, actor: socket.assigns.current_user) do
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

  def handle_event("add_note", %{"kind" => kind, "body" => body} = params, socket) do
    case String.trim(body) do
      "" ->
        {:noreply, socket}

      trimmed ->
        attrs = %{
          kind: String.to_existing_atom(kind),
          body: trimmed,
          profile_id: socket.assigns.profile.id,
          participant_ids: params["participant_ids"] || []
        }

        FollowUp.log_activity!(attrs, actor: socket.assigns.current_user)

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

    case Accounts.assign_follow_up_owner(
           socket.assigns.profile,
           %{follow_up_owner_id: blank_to_nil(owner_id)},
           actor: actor
         ) do
      {:ok, _profile} ->
        {:noreply,
         socket
         |> put_flash(:info, "Responsable de seguimiento actualizado.")
         |> reload_profile()
         |> assign_notes()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo asignar el responsable.")}
    end
  end

  def handle_event("toggle_photo_consent", _params, socket) do
    profile = socket.assigns.profile
    actor = socket.assigns.current_user

    updated =
      Accounts.set_photo_consent!(profile, %{photo_consent: !profile.photo_consent}, actor: actor)

    {:noreply,
     assign(socket,
       profile: %{
         profile
         | photo_consent: updated.photo_consent,
           photo_consent_at: updated.photo_consent_at
       }
     )}
  end

  def handle_event("toggle_household_form", _params, socket) do
    {:noreply, assign(socket, adding_household?: !socket.assigns.adding_household?)}
  end

  def handle_event("create_household", %{"name" => name}, socket) do
    case String.trim(name) do
      "" ->
        {:noreply, socket}

      trimmed ->
        actor = socket.assigns.current_user
        profile = socket.assigns.profile

        case Accounts.create_household(profile.id, %{name: trimmed}, actor: actor) do
          {:ok, _household} ->
            {:noreply,
             socket
             |> assign(adding_household?: false)
             |> put_flash(:info, "Hogar creado.")
             |> reload_profile()}

          {:error, _} ->
            {:noreply, put_flash(socket, :error, "No se pudo crear el hogar.")}
        end
    end
  end

  def handle_event("leave_household", _params, socket) do
    actor = socket.assigns.current_user

    case Accounts.leave_household(socket.assigns.profile, %{}, actor: actor) do
      {:ok, _profile} ->
        {:noreply,
         socket
         |> put_flash(:info, "Se quitó del hogar.")
         |> reload_profile()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo quitar del hogar.")}
    end
  end

  def handle_event("set_household_role", %{"household_role" => role}, socket) do
    actor = socket.assigns.current_user

    case Accounts.join_household(socket.assigns.profile, %{household_role: blank_to_nil(role)},
           actor: actor
         ) do
      {:ok, _profile} -> {:noreply, reload_profile(socket)}
      {:error, _} -> {:noreply, put_flash(socket, :error, "No se pudo actualizar el rol.")}
    end
  end

  # WhatsApp click-to-chat (ETAPA_9.md §5d): mismo `log-contact` que
  # `AttendanceAlertsLive`, disparado por el hook `.LogWhatsappContact`.
  def handle_event("log-contact", %{"profile" => profile_id} = params, socket) do
    kind = String.to_existing_atom(params["kind"] || "message")
    body = params["body"]

    case FollowUp.log_activity(%{kind: kind, profile_id: profile_id, body: body},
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

  # Casos de seguimiento (ETAPA_10.md §6c): los que el actor puede ver
  # (`ActorCanSeeCase`), el no cerrado primero. El responsable se edita aquí
  # solo si no hay caso abierto — con uno abierto manda el caso.
  defp assign_follow_up_cases(socket) do
    cases =
      FollowUp.list_follow_up_cases_for_profile!(socket.assigns.profile.id,
        actor: socket.assigns.current_user,
        load: [:track, :stage, :owner, :closure_reason]
      )

    assign(socket,
      follow_up_cases: cases,
      open_case: Enum.find(cases, &(&1.status != :closed))
    )
  end

  defp case_summary(%{status: :closed} = c),
    do: "cerrado#{c.closure_reason && ": #{c.closure_reason.name}"}"

  defp case_summary(%{status: :closure_requested} = c), do: "#{c.stage.name} · cierre solicitado"
  defp case_summary(c), do: c.stage.name

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  defp reload_profile(socket) do
    profile =
      socket.assigns.profile.id
      |> Accounts.get_profile_detail!(actor: socket.assigns.current_user)
      |> Ash.load!([:user, :follow_up_owner, household: [:members]],
        authorize?: false
      )

    assign(socket, profile: profile)
  end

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
      FollowUp.list_activities!(
        authorize?: false,
        query: [
          filter: [profile_id: profile_id],
          load: [:created_by, :assigned_to, :participants]
        ]
      )
      |> Enum.map(fn activity ->
        %{
          at: DateTime.to_date(activity.inserted_at),
          author:
            participant_names(activity.participants) ||
              (activity.created_by && activity.created_by.name),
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

  # "Ana y Luis" / "Ana, Luis y Pedro" — who was actually there, distinct
  # from the author (Etapa 9c, participantes múltiples). `nil` for rows with no participants (e.g. `:handoff` entries).
  defp participant_names([]), do: nil
  defp participant_names(nil), do: nil

  defp participant_names(participants) do
    names = participants |> Enum.map(& &1.name) |> Enum.sort()
    {last, init} = List.pop_at(names, -1)

    case init do
      [] -> last
      _ -> Enum.join(init, ", ") <> " y " <> last
    end
  end

  defp activity_tag(%{kind: :note}), do: nil
  defp activity_tag(%{kind: :call}), do: "Llamada"
  defp activity_tag(%{kind: :visit}), do: "Visita"
  defp activity_tag(%{kind: :message}), do: "Mensaje"
  defp activity_tag(%{kind: :handoff}), do: "Responsable"
  defp activity_tag(%{kind: :stage_change}), do: "Consolidación"
  defp activity_tag(%{kind: :case_opened}), do: "Caso abierto"
  defp activity_tag(%{kind: :case_closed}), do: "Caso cerrado"
  defp activity_tag(%{kind: :case_update}), do: "Caso"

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
        class="text-xs font-semibold text-base-content/70 hover:text-primary"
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
              <div class="text-[13px] leading-tight text-base-content/70">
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
                <div class="text-center text-[10px] text-base-content/70">{i + 1}</div>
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
              <div class="mb-2 text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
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
                      class="ml-1 rounded-full bg-base-300 px-1.5 py-0.5 text-[10px] font-semibold text-base-content/70"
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
                <p class="mt-1.5 text-[11px] text-base-content/70">
                  <span :if={note.tag} class="font-semibold text-[#7c1405]">{note.tag} · </span>
                  {note.author || "—"} · {EsDate.short(note.at)}
                </p>
              </div>

              <p :if={@notes == []} class="py-2 text-xs text-base-content/70">
                Todavía no hay notas.
              </p>

              <form
                :if={@adding_note?}
                id="add-note-form"
                phx-change="note_kind_changed"
                phx-submit="add_note"
                class="flex flex-col gap-2"
              >
                <select
                  aria-label="Tipo de membresía"
                  name="kind"
                  class="select select-sm w-fit rounded-[7px]"
                >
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
                <div :if={@note_kind in [:call, :visit, :message]} class="flex flex-col gap-1">
                  <label class="text-[11px] text-base-content/70">¿Quién participó?</label>
                  <select
                    name="participant_ids[]"
                    multiple
                    class="select select-sm min-h-16 w-fit min-w-40 rounded-[7px]"
                  >
                    <option value={@current_profile.id} selected>Yo mismo</option>
                    <option
                      :for={p <- @assignable_leaders}
                      :if={p.id != @current_profile.id}
                      value={p.id}
                    >
                      {p.name}
                    </option>
                  </select>
                </div>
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
              <span :if={!@profile.phone} class="text-base-content/70">—</span>
            </.fact>
            <.fact label="Cumpleaños">
              {(@profile.date_of_birth && EsDate.day_month(@profile.date_of_birth)) || "—"}
            </.fact>
            <.fact label="Ingresó">{EsDate.month_year(@profile.inserted_at)}</.fact>
            <.fact label="Ocupación">{@profile.occupation || "—"}</.fact>
            <.fact label="Domicilio">{@profile.address || "—"}</.fact>
            <.fact label="Grupos">
              <span :if={@memberships == []} class="text-base-content/70">Sin grupos</span>
              <span :for={{m, i} <- Enum.with_index(@memberships)}>
                <span :if={i > 0} class="text-base-content/70"> · </span>
                <.link navigate={~p"/groups/#{m.group_id}/dashboard"} class="link link-hover">
                  {membership_label(m)}
                </.link>
              </span>
            </.fact>
            <.fact :if={@profile.user} label="Correo">{@profile.user.email}</.fact>
            <.fact label="Responsable de seguimiento">
              <div :if={@open_case} id="follow-up-owner-from-case" class="text-[13px]">
                {(@open_case.owner && @open_case.owner.name) || "Sin asignar"}
                <span class="text-[11px] text-base-content/70">· se cambia desde el caso</span>
              </div>
              <form
                :if={!@open_case}
                id="follow-up-owner-form"
                phx-change="assign_follow_up_owner"
              >
                <select
                  name="owner_id"
                  aria-label="Responsable de seguimiento"
                  class="select select-xs w-full rounded-[7px]"
                >
                  <option value="">Sin asignar</option>
                  <option
                    value={@current_profile.id}
                    selected={@profile.follow_up_owner_id == @current_profile.id}
                  >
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
            <.fact label="Seguimiento">
              <span :if={@follow_up_cases == []} class="text-base-content/70">Sin casos</span>
              <ul :if={@follow_up_cases != []} id="follow-up-cases" class="flex flex-col gap-1">
                <li :for={c <- @follow_up_cases}>
                  <.link navigate={~p"/consolidacion/casos/#{c.id}"} class="link link-hover">
                    {c.track.name}
                  </.link>
                  <span class="text-[11px] text-base-content/70">
                    · {case_summary(c)}
                  </span>
                </li>
              </ul>
            </.fact>
            <.fact label="Consentimiento de foto">
              <button
                type="button"
                phx-click="toggle_photo_consent"
                class={[
                  "rounded-full px-2 py-0.5 text-[11px] font-semibold",
                  (@profile.photo_consent && "bg-secondary/20 text-secondary") ||
                    "bg-base-300 text-base-content/70"
                ]}
              >
                {(@profile.photo_consent && "Sí") || "No"}
              </button>
              <span :if={@profile.photo_consent_at} class="ml-2 text-[11px] text-base-content/70">
                desde {EsDate.short(DateTime.to_date(@profile.photo_consent_at))}
              </span>
            </.fact>
            <.fact label="Hogar">
              <div :if={@profile.household}>
                <div class="flex flex-wrap items-center gap-2">
                  <span class="font-semibold">{@profile.household.name}</span>
                  <button
                    type="button"
                    phx-click="leave_household"
                    class="text-[11px] text-base-content/70 hover:text-primary"
                    data-confirm="¿Quitar a esta persona del hogar?"
                  >
                    Salir del hogar
                  </button>
                </div>
                <div class="mt-1 flex flex-wrap gap-x-2 gap-y-1 text-[12px]">
                  <span
                    :for={{m, i} <- Enum.with_index(@profile.household.members)}
                    :if={m.id != @profile.id}
                  >
                    <span :if={i > 0} class="text-base-content/70"> · </span>
                    <.link navigate={~p"/profiles/#{m.id}"} class="link link-hover">
                      {m.name}
                    </.link>
                  </span>
                  <span :if={length(@profile.household.members) <= 1} class="text-base-content/70">
                    Sin más miembros todavía.
                  </span>
                </div>
                <form id="household-role-form" phx-change="set_household_role" class="mt-1.5">
                  <select name="household_role" class="select select-xs rounded-[7px]">
                    <option value="" selected={is_nil(@profile.household_role)}>
                      Rol en el hogar
                    </option>
                    <option value="head" selected={@profile.household_role == :head}>Jefe(a)</option>
                    <option value="spouse" selected={@profile.household_role == :spouse}>
                      Cónyuge
                    </option>
                    <option value="child" selected={@profile.household_role == :child}>
                      Hijo(a)
                    </option>
                    <option value="other" selected={@profile.household_role == :other}>Otro</option>
                  </select>
                </form>
              </div>

              <div :if={!@profile.household}>
                <button
                  :if={!@adding_household?}
                  type="button"
                  phx-click="toggle_household_form"
                  class="text-[12px] font-semibold text-primary hover:underline"
                >
                  + Agregar a un hogar
                </button>
                <form :if={@adding_household?} phx-submit="create_household" class="flex gap-1.5">
                  <input
                    type="text"
                    name="name"
                    placeholder="Ej: Familia Pérez"
                    required
                    autofocus
                    class="min-w-0 flex-1 rounded-[7px] border border-base-300 bg-base-100 px-2 py-1 text-[12px]"
                  />
                  <button type="submit" class="btn btn-xs btn-primary rounded-[7px]">Crear</button>
                </form>
              </div>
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
      <div class="text-[11px] text-base-content/70">{@label}</div>
      <div class="mt-0.5 text-[13px] leading-snug">{render_slot(@inner_block)}</div>
    </div>
    """
  end
end
