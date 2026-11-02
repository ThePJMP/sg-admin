defmodule SgAdminWeb.ProfileComponents do
  @moduledoc """
  Sections of the person detail (`SgAdminWeb.ProfileLive`): attendance, leader
  notes and the facts panel with its edit form. Events (`phx-click`,
  `phx-submit`, `phx-change`) go to the parent LiveView.
  """
  use SgAdminWeb, :html

  alias SgAdminWeb.ContactLinks
  alias SgAdminWeb.Helpers.EsDate

  @doc "Headline attendance for the reference event plus the per-event breakdown."
  attr :attendance, :map, required: true

  def attendance_card(assigns) do
    ~H"""
    <div class="rounded-lg border border-base-300 bg-base-100 p-4">
      <% {headline, detail} = ref_headline(@attendance.reference) %>
      <div class="flex flex-col gap-1">
        <div class="text-[28px] font-bold leading-none -tracking-[0.02em]">{headline}</div>
        <div class="text-[13px] leading-tight text-base-content/70">{detail}</div>
      </div>

      <div :if={@attendance.reference} class="mt-3.5 flex max-w-md gap-1.5">
        <div
          :for={{status, i} <- Enum.with_index(@attendance.reference.statuses)}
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
            <div class="w-20 flex-none text-right text-[11px] font-semibold text-error">
              {streak_chip(entry.streak)}
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  @doc "Leader notes and tasks: the form and the timeline."
  attr :adding_note?, :boolean, required: true
  attr :assignable_leaders, :list, required: true
  attr :current_profile, :map, required: true
  attr :note_kind, :any, required: true
  attr :notes, :list, required: true

  def notes_card(assigns) do
    ~H"""
    <div class="rounded-lg border border-base-300 bg-base-100 p-4">
      <div class="mb-3 flex items-center justify-between gap-2">
        <div class="text-sm font-semibold">Notas y recordatorios</div>
      </div>

      <div class="flex flex-col gap-2.5">
        <div
          :for={note <- @notes}
          class="rounded-[7px] border border-base-200 bg-base-200 px-3 py-2.5"
        >
          <p class="text-[13px] leading-relaxed">{note.body}</p>
          <p class="mt-1.5 text-[11px] text-base-content/70">
            <span :if={note.tag} class="font-semibold text-error">{note.tag} · </span>
            {note.author || "—"} · {EsDate.short(note.at)}
          </p>
          <div :if={Map.get(note, :pending_task?)} class="mt-2 flex gap-2">
            <button
              type="button"
              phx-click="complete-task"
              phx-value-activity={note.id}
              class="btn btn-xs btn-primary rounded-[7px]"
            >
              Completar
            </button>
            <button
              type="button"
              phx-click="postpone-task"
              phx-value-activity={note.id}
              class="btn btn-xs btn-ghost rounded-[7px]"
            >
              Posponer
            </button>
          </div>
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
            aria-label="Tipo de actividad"
            name="kind"
            class="select select-sm w-fit rounded-[7px]"
          >
            <option value="note" selected={@note_kind == :note}>Nota</option>
            <option value="call" selected={@note_kind == :call}>Llamada</option>
            <option value="visit" selected={@note_kind == :visit}>Visita ya hecha</option>
            <option value="message" selected={@note_kind == :message}>Mensaje</option>
            <option value="task" selected={@note_kind == :task}>Recordatorio (con fecha)</option>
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
          <p :if={@note_kind == :visit} class="text-[11px] text-base-content/70">
            Registra una visita que ya hiciste. Para acordarte de una futura, elige «Recordatorio».
          </p>
          <div :if={@note_kind in [:call, :visit, :message]} class="flex flex-col gap-1">
            <label for="note-occurred-on" class="text-[11px] text-base-content/70">¿Cuándo fue?</label>
            <input
              id="note-occurred-on"
              type="date"
              name="occurred_on"
              value={SgAdmin.LocalDate.today()}
              max={SgAdmin.LocalDate.today()}
              class="w-fit rounded-[7px] border border-base-300 bg-base-100 px-2.5 py-1.5 text-[13px]"
            />
          </div>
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

        <div :if={!@adding_note?} class="flex flex-wrap gap-2">
          <button
            :for={
              {kind, label} <- [
                {"note", "Agregar una nota"},
                {"call", "Registrar una llamada"},
                {"visit", "Registrar una visita"},
                {"task", "Dejar un recordatorio"}
              ]
            }
            type="button"
            phx-click="toggle_note_form"
            phx-value-kind={kind}
            class="rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 py-2 text-[13px] font-semibold hover:bg-base-200"
          >
            {label}
          </button>
        </div>
      </div>
    </div>
    """
  end

  @doc "Facts about the person (view) and the edit form, household and follow-up owner."
  attr :adding_household?, :boolean, required: true
  attr :assignable_leaders, :list, required: true
  attr :current_profile, :map, required: true
  attr :editing, :boolean, required: true
  attr :follow_up_cases, :list, required: true
  attr :memberships, :list, required: true
  attr :open_case, :any, required: true
  attr :profile, :map, required: true

  def facts_panel(assigns) do
    ~H"""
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
                name: @profile.first_name || @profile.name,
                leader: @current_profile.name,
                group: first_group_name(@memberships) || "tu grupo"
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
            <button
              :if={m.kind == :guest and m.active}
              type="button"
              phx-click="convert-guest"
              phx-value-id={m.id}
              class="btn btn-xs btn-primary ml-1 rounded-[7px]"
            >
              Convertir a miembro
            </button>
          </span>
        </.fact>
        <.fact :if={@profile.user} label="Correo">{@profile.user.email}</.fact>
        <.fact label="Responsable de seguimiento">
          <div :if={@open_case} id="follow-up-owner-from-case" class="text-[13px]">
            {(@open_case.owner && @open_case.owner.name) || "Sin asignar"}
            <span class="text-[11px] text-base-content/70">· se cambia desde el seguimiento</span>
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
          <span :if={@follow_up_cases == []} class="text-base-content/70">Sin seguimientos</span>
          <ul :if={@follow_up_cases != []} id="follow-up-cases" class="flex flex-col gap-1">
            <li :for={c <- @follow_up_cases}>
              <.link navigate={~p"/consolidation/cases/#{c.id}"} class="link link-hover">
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

  def event_title(%{title: title}) when is_binary(title) and title != "", do: title

  def event_title(_), do: "reunión"

  defp membership_label(membership) do
    role =
      case {membership.kind, membership.role} do
        {:guest, _} -> "invitado"
        {_, r} when r in [:leader, :coordinator] -> "líder"
        _ -> "miembro"
      end

    "#{membership.group.name} (#{role})"
  end

  # Attendance status over time is categorical, not a magnitude — one equal
  # cell per week coloured by status (a heatmap row), the same visual used in
  # the roster, the people index and the alerts screen. No fake bar heights.
  # Border style/width carries the status too, not just color
  # (handoff_ux_sugerencias.md #7).
  defp cell_class(:present), do: "bg-success"

  defp cell_class(:justified), do: "bg-warning border border-dashed border-base-content/40"

  defp cell_class(:absent), do: "bg-error border-2 border-base-content/60"

  defp cell_class(_), do: "bg-[#eae7e7] border border-dotted border-base-content/30"

  # Pads the strip to at least `n` cells, "no data" at the front.
  defp padded(statuses, n) do
    List.duplicate(:unmarked, max(0, n - length(statuses))) ++ statuses
  end

  # Few meetings make a percentage look more precise than it is, so the
  # headline is the raw count ("1 de 4 reuniones") and the percent goes below.
  defp ref_headline(nil), do: {"—", "sin eventos con seguimiento"}

  defp ref_headline(%{meeting_count: 0} = entry),
    do: {"Sin reuniones registradas", event_title(entry.event)}

  defp ref_headline(entry) do
    noun = if entry.meeting_count == 1, do: "reunión", else: "reuniones"

    {"#{entry.present_count} de #{entry.meeting_count} #{noun}",
     "asistencia #{entry.percent}% · #{event_title(entry.event)}"}
  end

  defp streak_chip(0), do: nil

  defp streak_chip(1), do: "↓ 1 semana"

  defp streak_chip(n), do: "↓ #{n} semanas"

  defp case_summary(%{status: :closed} = c),
    do: "cerrado#{c.closure_reason && ": #{c.closure_reason.name}"}"

  defp case_summary(%{status: :closure_requested} = c),
    do: "#{c.stage.name} · cierre pendiente de aprobar"

  defp case_summary(c), do: c.stage.name

  defp first_group_name([]), do: nil

  defp first_group_name([%{group: %{name: name}} | _]), do: name
end
