defmodule SgAdminWeb.MembersComponents do
  @moduledoc """
  Sections of the leader-facing group roster (`SgAdminWeb.MembersLive`): header,
  leadership, people, registro card and the «Añadir personas» modal. Events
  (`phx-click`, `phx-submit`) go to the parent LiveView.
  """
  use SgAdminWeb, :html

  import SgAdminWeb.GroupRosterComponents, only: [access_label: 1, at_risk_date?: 1]

  alias SgAdminWeb.Components.GroupSwitcher
  alias SgAdminWeb.Helpers.EsDate
  alias SgAdminWeb.Helpers.GroupRoster
  alias SgAdmin.Groups

  @doc "Group title, mobile group switcher and links to the group's panels."
  attr :group, :map, required: true
  attr :switcher_rows, :list, required: true
  attr :tracked_events, :list, required: true

  def group_header(assigns) do
    ~H"""
    <div>
      <div class="flex items-start justify-between gap-4">
        <div>
          <div class="flex items-center gap-2">
            <GroupSwitcher.mobile_trigger
              rows={@switcher_rows}
              current_group_name={@group.name}
            />
            <p class="text-xs font-semibold uppercase tracking-wide text-primary">
              Miembros
            </p>
          </div>
          <h2 class="text-xl font-bold">{@group.name}</h2>
        </div>
        <button
          type="button"
          phx-click="open_add_modal"
          class="btn btn-primary btn-sm whitespace-nowrap"
        >
          Añadir personas
        </button>
      </div>

      <div class="mt-4 flex flex-wrap gap-2">
        <.link navigate={~p"/groups/#{@group.id}/dashboard"} class="btn btn-soft btn-sm">
          Panel del grupo
        </.link>
        <.link
          :for={event <- @tracked_events}
          navigate={~p"/events/#{event.id}/dashboard"}
          class="btn btn-soft btn-sm"
        >
          Panel · {event.title || "Evento"}
        </.link>
        <.link navigate={~p"/groups/#{@group.id}/attendance"} class="btn btn-soft btn-sm">
          Tomar asistencia
        </.link>
      </div>
    </div>
    """
  end

  @doc "The group's people (members and guests) with approval, attendance and removal controls."
  attr :current_user, :map, required: true
  attr :group_type_settings, :any, required: true
  attr :just_added_ids, :any, required: true
  attr :last_attendance, :map, required: true
  attr :memberships, :list, required: true
  attr :pending_remove_id, :any, required: true

  def people_section(assigns) do
    ~H"""
    <section>
      <div class="mb-3">
        <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
          Personas del grupo
        </h3>
        <p class="mt-1 max-w-[56ch] text-xs text-base-content/70">
          Quiénes aparecen en la lista cuando este grupo toma asistencia. Sacar a alguien no
          borra su historial: deja de contar desde la fecha del cambio.
        </p>
      </div>

      <div class="overflow-x-auto rounded-lg border border-base-300 bg-base-100">
        <table class="w-full min-w-[640px] text-[13px] max-md:block max-md:min-w-0">
          <thead class="max-md:hidden">
            <tr class="text-[11px] font-semibold text-base-content/70 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-3 [&>th]:py-2.5 [&>th:first-child]:pl-4">
              <th class="text-left">Nombre</th>
              <th class="text-left">Rol</th>
              <th class="text-left">Acceso</th>
              <th class="text-left">Última asist.</th>
              <th></th>
            </tr>
          </thead>
          <tbody class="max-md:block">
            <tr
              :for={m <- @memberships}
              class={
                [
                  "[&>td]:border-b [&>td]:border-base-200 [&>td]:px-3 [&>td]:py-2.5 [&>td:first-child]:pl-4 last:[&>td]:border-0",
                  # móvil: cada fila es una tarjeta (nombre, rol y acciones), sin scroll horizontal
                  "max-md:flex max-md:flex-wrap max-md:items-center max-md:gap-x-3 max-md:gap-y-2 max-md:border-b max-md:border-base-200 max-md:px-4 max-md:py-3 max-md:[&>td]:border-0! max-md:[&>td]:p-0!",
                  row_state(m) == :inactive && "opacity-50"
                ]
              }
            >
              <td class="max-md:basis-full">
                <div class="flex flex-wrap items-center gap-2">
                  <SgAdminWeb.AdminComponents.admin_name_link navigate={~p"/profiles/#{m.profile_id}"}>
                    <span class="font-semibold">{m.profile.name}</span>
                  </SgAdminWeb.AdminComponents.admin_name_link>
                  <span :if={m.kind == :guest} class="badge badge-sm badge-info">invitado</span>
                  <span
                    :if={m.approval_status == :pending}
                    class="badge badge-sm badge-warning"
                  >
                    pendiente
                  </span>
                  <span
                    :if={m.approval_status == :rejected}
                    class="badge badge-sm badge-error"
                  >
                    rechazado
                  </span>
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
                      {SgAdminWeb.RoleLabels.role_label(@group_type_settings, r)}
                    </option>
                  </select>
                </form>
              </td>
              <td class="max-md:hidden">
                <SgAdminWeb.AdminComponents.admin_pill kind={
                  if access_label(m), do: :tag, else: :plain
                }>
                  {access_label(m) || "Sin acceso"}
                </SgAdminWeb.AdminComponents.admin_pill>
              </td>
              <td class="max-md:hidden">
                <% last = Map.get(@last_attendance, m.profile_id) %>
                <SgAdminWeb.AdminComponents.admin_pill kind={
                  if last && !at_risk_date?(last), do: :plain, else: :alert
                }>
                  {(last && EsDate.short(last)) || "Nunca"}
                </SgAdminWeb.AdminComponents.admin_pill>
              </td>
              <td class="whitespace-nowrap text-right max-md:ml-auto">
                <div
                  :if={row_state(m) == :pending}
                  class="flex items-center justify-end gap-3"
                >
                  <button
                    :if={can_approve?(m, @current_user)}
                    phx-click="approve"
                    phx-value-id={m.id}
                    class="btn btn-primary btn-xs"
                  >
                    Aprobar
                  </button>
                  <button
                    :if={can_approve?(m, @current_user)}
                    phx-click="reject"
                    phx-value-id={m.id}
                    class="btn btn-ghost btn-xs"
                  >
                    Rechazar
                  </button>
                </div>

                <div
                  :if={row_state(m) == :guest}
                  class="flex items-center justify-end gap-3"
                >
                  <button
                    phx-click="convert_to_member"
                    phx-value-id={m.id}
                    class="btn btn-primary btn-xs"
                  >
                    Convertir a miembro
                  </button>
                </div>

                <div
                  :if={row_state(m) == :active && @pending_remove_id != m.id}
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
                  :if={row_state(m) == :active && @pending_remove_id == m.id}
                  class="flex items-center justify-end gap-2"
                >
                  <span class="text-sm text-base-content/70">¿Sacar del grupo?</span>
                  <button
                    phx-click="do_remove"
                    phx-value-id={m.id}
                    class="btn btn-error btn-xs"
                  >
                    Sí, sacar
                  </button>
                  <button phx-click="cancel_remove" class="btn btn-outline btn-xs">No</button>
                </div>

                <div
                  :if={row_state(m) == :inactive}
                  class="flex items-center justify-end gap-3"
                >
                  <button
                    phx-click="reactivate"
                    phx-value-id={m.id}
                    class="btn btn-ghost btn-xs"
                  >
                    Reactivar
                  </button>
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

  @doc "Side card with the group's attendance record and its reporting events."
  attr :attendance_record, :map, required: true
  attr :reporting_events, :list, required: true

  def attendance_record_card(assigns) do
    ~H"""
    <aside class="space-y-5">
      <div class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
          Eventos que reporta
        </div>
        <p :if={@reporting_events == []} class="mt-2 text-sm text-base-content/70">
          Ninguno todavía.
        </p>
        <ul :if={@reporting_events != []} class="mt-2 space-y-1">
          <li :for={title <- @reporting_events} class="text-sm font-semibold">{title}</li>
        </ul>
      </div>

      <div class="rounded-lg border border-base-300 bg-base-100 p-4">
        <div class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
          Registro
        </div>
        <dl class="mt-2 space-y-2 text-sm">
          <div class="flex items-center justify-between">
            <dt class="text-base-content/70">Reuniones · últimas {@attendance_record.window} sem.</dt>
            <dd class="font-semibold">
              {@attendance_record.weeks_with_meeting}/{@attendance_record.window}
            </dd>
          </div>
          <div class="flex items-center justify-between">
            <dt class="text-base-content/70">Personas activas</dt>
            <dd class="font-semibold">{@attendance_record.active_people}</dd>
          </div>
          <div class="flex items-center justify-between">
            <dt class="text-base-content/70">En alerta</dt>
            <dd class="font-semibold">{@attendance_record.at_risk}</dd>
          </div>
        </dl>
      </div>
    </aside>
    """
  end

  defp can_approve?(membership, actor) do
    Groups.can_approve_membership?(actor, membership)
  end

  # single-source-of-truth for which action(s) a row's trailing cell shows.
  defp row_state(%{approval_status: :pending}), do: :pending

  defp row_state(%{kind: :guest}), do: :guest

  defp row_state(%{active: true}), do: :active

  defp row_state(_), do: :inactive
end
