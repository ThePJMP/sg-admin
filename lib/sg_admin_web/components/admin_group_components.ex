defmodule SgAdminWeb.AdminGroupComponents do
  @moduledoc """
  Sections of the admin group detail (`SgAdminWeb.AdminGroupLive`): identity
  form, «Dentro de», leadership, people, the registro card and the
  «Añadir personas» modal. Events (`phx-click`, `phx-submit`) go to the
  parent LiveView.
  """
  use SgAdminWeb, :html

  import SgAdminWeb.GroupRosterComponents, only: [access_label: 1, at_risk_date?: 1]

  alias SgAdminWeb.Helpers.EsDate
  alias SgAdminWeb.Helpers.GroupRoster

  @doc "Name and group-type form (`#group-form`, submitted by the header's «Guardar grupo»)."
  attr :form, :any, required: true
  attr :group, :map, required: true
  attr :type_options, :list, required: true

  def identity_form(assigns) do
    ~H"""
    <form id="group-form" phx-submit="save" class="grid grid-cols-1 gap-4 sm:grid-cols-2">
      <label class="flex flex-col gap-1.5">
        <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
          Nombre del grupo
        </span>
        <input
          name="name"
          value={@form.params["name"]}
          class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
        />
      </label>
      <label class="flex flex-col gap-1.5">
        <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
          Tipo de grupo
        </span>
        <select
          name="group_type_id"
          class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
        >
          <option value="">Sin tipo</option>
          <option
            :for={type <- @type_options}
            value={type.id}
            selected={type.id == @group.group_type_id}
          >
            {type.name}
          </option>
        </select>
      </label>
    </form>
    """
  end

  @doc "«Dentro de»: where the group hangs in the hierarchy, with the move picker."
  attr :group, :map, required: true
  attr :moving?, :boolean, required: true
  attr :parent_options, :list, required: true

  def move_section(assigns) do
    ~H"""
    <section>
      <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
        Dentro de
      </h3>
      <p class="mt-1 max-w-[56ch] text-xs text-base-content/70">
        El grupo que lo contiene, no necesariamente una red: puede colgar de otro
        grupo si su tipo lo admite, o directamente de la organización.
      </p>
      <div class="mt-2 rounded-lg border border-base-300 bg-base-100 p-4">
        <div :if={!@moving?} class="flex flex-wrap items-center justify-between gap-3">
          <div class="min-w-0">
            <div class="text-sm font-semibold">
              {(@group.parent && @group.parent.name) || "Directamente bajo la organización"}
            </div>
            <div :if={@group.parent} class="mt-0.5 text-xs text-base-content/70">
              {(@group.parent.group_type && @group.parent.group_type.name) || "Sin tipo"}
            </div>
          </div>
          <button phx-click="toggle_move" class="btn btn-outline btn-xs">Mover</button>
        </div>

        <form
          :if={@moving?}
          phx-submit="move"
          class="flex flex-wrap items-center gap-2"
        >
          <select
            name="parent_id"
            class="h-9 min-w-[220px] flex-1 rounded-[7px] border border-base-300 bg-base-100 px-2 text-[13px]"
          >
            <option value="">Directamente bajo la organización</option>
            <option
              :for={p <- @parent_options}
              value={p.id}
              selected={p.id == @group.parent_id}
            >
              {p.label}
            </option>
          </select>
          <button type="submit" class="btn btn-primary btn-sm">Mover aquí</button>
          <button type="button" phx-click="toggle_move" class="btn btn-ghost btn-sm">
            Cancelar
          </button>
        </form>
      </div>
    </section>
    """
  end

  @doc "The group's people, with attendance, access and the inline «Sacar» confirmation."
  attr :group_type_settings, :any, required: true
  attr :just_added_ids, :any, required: true
  attr :last_attendance, :map, required: true
  attr :memberships, :list, required: true
  attr :pending_remove_id, :any, required: true

  def members_section(assigns) do
    ~H"""
    <section>
      <div class="mb-3 flex flex-wrap items-end justify-between gap-3">
        <div>
          <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
            Personas del grupo
          </h3>
          <p class="mt-1 max-w-[56ch] text-xs text-base-content/70">
            Quiénes aparecen en la lista cuando este grupo toma asistencia. Sacar a alguien no
            borra su historial: deja de contar desde la fecha del cambio.
          </p>
        </div>
        <button phx-click="open_add_modal" class="btn btn-primary btn-sm whitespace-nowrap">
          Añadir personas
        </button>
      </div>

      <div class="overflow-x-auto rounded-lg border border-base-300 bg-base-100">
        <table class="w-full min-w-[600px] text-[13px]">
          <thead>
            <tr class="text-[11px] font-semibold text-base-content/70 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-3 [&>th]:py-2.5 [&>th:first-child]:pl-4">
              <th class="text-left">Nombre</th>
              <th class="text-left">Rol</th>
              <th class="text-left">Acceso</th>
              <th class="text-left">Última asist.</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={m <- @memberships}
              class="[&>td]:border-b [&>td]:border-base-200 [&>td]:px-3 [&>td]:py-2.5 [&>td:first-child]:pl-4 last:[&>td]:border-0"
            >
              <td>
                <div class="flex flex-wrap items-center gap-2">
                  <.admin_name_link navigate={~p"/profiles/#{m.profile_id}"}>
                    <span class="font-semibold">{m.profile.name}</span>
                  </.admin_name_link>
                  <span :if={m.label} class="text-xs text-base-content/70">· {m.label}</span>
                  <span
                    :if={MapSet.member?(@just_added_ids, m.profile_id)}
                    class="inline-block bg-error px-1.5 py-0.5 text-[11px] font-bold uppercase tracking-wide text-error-content"
                  >
                    Recién añadida
                  </span>
                </div>
                <div class="mt-0.5 text-xs text-base-content/70">
                  Desde {GroupRoster.since_label(m.inserted_at)}
                </div>
              </td>
              <td>
                <form id={"role-#{m.id}"} phx-change="set_role" phx-value-id={m.id}>
                  <select
                    aria-label="Rol"
                    name="role"
                    class="h-8 rounded-[7px] border border-base-300 bg-base-100 px-2 text-[13px]"
                  >
                    <option
                      :for={r <- [:member, :leader, :coordinator]}
                      value={r}
                      selected={m.role == r}
                    >
                      {role_label(@group_type_settings, r)}
                    </option>
                  </select>
                </form>
                <form
                  id={"details-#{m.id}"}
                  phx-change="set_details"
                  phx-value-id={m.id}
                  class="mt-1.5 flex flex-wrap items-center gap-x-3 gap-y-1"
                >
                  <input
                    type="text"
                    name="label"
                    value={m.label}
                    aria-label="Etiqueta"
                    placeholder={role_label(@group_type_settings, m.role)}
                    maxlength="40"
                    phx-debounce="blur"
                    class="h-7 w-36 rounded-[7px] border border-base-300 bg-base-100 px-2 text-xs"
                  />
                  <label
                    :if={m.role != :member}
                    class="flex items-center gap-1.5 text-xs text-base-content/70"
                  >
                    <input type="hidden" name="responsible" value="false" />
                    <input
                      type="checkbox"
                      name="responsible"
                      value="true"
                      checked={m.responsible?}
                      class="checkbox checkbox-xs"
                    /> Responsable
                  </label>
                </form>
              </td>
              <td>
                <.admin_pill kind={if access_label(m), do: :tag, else: :plain}>
                  {access_label(m) || "Sin acceso"}
                </.admin_pill>
              </td>
              <td>
                <% last = Map.get(@last_attendance, m.profile_id) %>
                <.admin_pill kind={if last && !at_risk_date?(last), do: :plain, else: :alert}>
                  {(last && EsDate.short(last)) || "Nunca"}
                </.admin_pill>
              </td>
              <td class="whitespace-nowrap text-right">
                <div
                  :if={@pending_remove_id != m.id}
                  class="flex items-center justify-end gap-3"
                >
                  <button
                    phx-click="ask_remove"
                    phx-value-id={m.id}
                    class="link link-hover text-sm text-base-content/70"
                  >
                    Sacar
                  </button>
                </div>
                <div
                  :if={@pending_remove_id == m.id}
                  class="flex items-center justify-end gap-2"
                >
                  <span class="text-sm text-base-content/70">¿Sacar del grupo?</span>
                  <button phx-click="do_remove" phx-value-id={m.id} class="btn btn-error btn-xs">
                    Sí, sacar
                  </button>
                  <button phx-click="cancel_remove" class="btn btn-outline btn-xs">No</button>
                </div>
              </td>
            </tr>
            <tr :if={@memberships == []}>
              <td colspan="5" class="px-4 py-8 text-center text-sm text-base-content/70">
                Nadie en el grupo todavía.
              </td>
            </tr>
          </tbody>
        </table>
      </div>
    </section>
    """
  end

  @doc "Side card with the group's attendance record and the events its type reports to."
  attr :group, :map, required: true
  attr :attendance_record, :map, required: true
  attr :reporting_events, :list, required: true

  def attendance_record_card(assigns) do
    ~H"""
    <aside class="space-y-5">
      <div class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
          Eventos que reporta
        </div>
        <p class="mt-2 text-xs text-base-content/70">
          Lo decide el tipo <strong class="text-base-content">{(@group.group_type && @group.group_type.name) || "—"}</strong>, no el grupo. Para cambiarlo hay que editar el tipo.
        </p>
        <div class="mt-3 flex flex-col gap-2">
          <div
            :for={name <- @reporting_events}
            class="rounded-[7px] border border-base-300 px-3 py-2 text-[13px] font-semibold text-base-content/70"
          >
            {name}
          </div>
          <p :if={@reporting_events == []} class="text-xs text-base-content/70">
            Este tipo no reporta ningún evento.
          </p>
        </div>
        <.link
          :if={@group.group_type_id}
          navigate={~p"/admin/group-types/#{@group.group_type_id}"}
          class="btn btn-outline btn-sm mt-3 w-full"
        >
          Editar tipo {@group.group_type && @group.group_type.name}
        </.link>
      </div>

      <div class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
          Registro
        </div>
        <div class="mt-2 text-4xl font-extrabold tracking-tight tabular-nums">
          {@attendance_record.weeks_with_meeting}/{@attendance_record.window}
        </div>
        <div class="mt-0.5 text-xs text-base-content/70">
          de las últimas {@attendance_record.window} semanas con registro
        </div>
        <div class="my-4 h-px bg-base-200"></div>
        <dl class="grid grid-cols-[auto_1fr] gap-x-4 gap-y-2 text-[13px]">
          <dt class="text-base-content/70">Personas activas</dt>
          <dd class="font-semibold">{@attendance_record.active_people}</dd>
          <dt class="text-base-content/70">En riesgo hoy</dt>
          <dd class="font-semibold">{@attendance_record.at_risk}</dd>
        </dl>
        <p class="mt-3 text-xs text-base-content/70">
          Los porcentajes de asistencia viven en el Panel de red, acotados a un evento.
        </p>
      </div>

      <div class="rounded-lg border border-error/40 bg-base-100 p-4">
        <div class="mb-2 text-[11px] font-semibold uppercase tracking-wide text-error">
          Zona destructiva
        </div>
        <button
          :if={!@group.archived_at}
          phx-click="dialog_open"
          phx-value-which="archive"
          class="btn btn-outline btn-sm w-full"
        >
          Archivar grupo
        </button>
        <button
          :if={permanent_delete_enabled?()}
          phx-click="dialog_open"
          phx-value-which="delete"
          class="btn btn-outline btn-error btn-sm mt-2 w-full"
        >
          Borrar definitivamente
        </button>
      </div>
    </aside>
    """
  end
end
