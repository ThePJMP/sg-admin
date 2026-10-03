defmodule SgAdminWeb.MembersComponents do
  @moduledoc """
  Sections of the leader-facing group roster (`SgAdminWeb.MembersLive`): header,
  leadership, people, registro card and the «Añadir personas» modal. Events
  (`phx-click`, `phx-submit`) go to the parent LiveView.
  """
  use SgAdminWeb, :html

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

  @doc "Leadership roles and their people."
  attr :group, :map, required: true
  attr :group_type_settings, :any, required: true
  attr :leadership, :list, required: true

  def leadership_section(assigns) do
    ~H"""
    <section>
      <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
        Responsables
      </h3>
      <p class="mt-1 max-w-[56ch] text-xs text-base-content/70">
        Un grupo puede tener varios. Los nombres de los roles los define
        <%= if @group.group_type do %>
          el tipo <strong class="text-base-content">{@group.group_type.name}</strong>.
        <% else %>
          el tipo de grupo.
        <% end %>
      </p>

      <div class="mt-2 rounded-lg border border-base-300 bg-base-100">
        <div
          :for={{role, people} <- @leadership}
          class="flex gap-4 border-b border-base-200 px-4 py-3.5 last:border-0"
        >
          <div class="w-[104px] flex-none pt-0.5 text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
            {SgAdminWeb.RoleLabels.role_label(@group_type_settings, role)}
          </div>
          <div class="min-w-0 flex-1 space-y-1">
            <p :if={people == []} class="text-sm text-base-content/70">Sin asignar</p>
            <div :for={m <- people} class="flex flex-wrap items-center gap-2">
              <span class="text-sm font-semibold">{m.profile.name}</span>
              <% {kind, text} = leadership_status(m) %>
              <SgAdminWeb.AdminComponents.admin_pill kind={kind}>
                {text}
              </SgAdminWeb.AdminComponents.admin_pill>
            </div>
          </div>
        </div>
      </div>
    </section>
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
        <table class="w-full min-w-[640px] text-[13px]">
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
              class={[
                "[&>td]:border-b [&>td]:border-base-200 [&>td]:px-3 [&>td]:py-2.5 [&>td:first-child]:pl-4 last:[&>td]:border-0",
                row_state(m) == :inactive && "opacity-50"
              ]}
            >
              <td>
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
                      :for={r <- [:member, :sub_leader, :leader, :coordinator]}
                      value={r}
                      selected={m.role == r}
                    >
                      {SgAdminWeb.RoleLabels.role_label(@group_type_settings, r)}
                    </option>
                  </select>
                </form>
              </td>
              <td>
                <SgAdminWeb.AdminComponents.admin_pill kind={
                  if access_label(m), do: :tag, else: :plain
                }>
                  {access_label(m) || "Sin acceso"}
                </SgAdminWeb.AdminComponents.admin_pill>
              </td>
              <td>
                <% last = Map.get(@last_attendance, m.profile_id) %>
                <SgAdminWeb.AdminComponents.admin_pill kind={
                  if last && !at_risk_date?(last), do: :plain, else: :alert
                }>
                  {(last && EsDate.short(last)) || "Nunca"}
                </SgAdminWeb.AdminComponents.admin_pill>
              </td>
              <td class="whitespace-nowrap text-right">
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

  @doc "«Añadir personas» modal: search the church catalog, select, create inline."
  attr :add_kind, :atom, required: true
  attr :add_modal_open?, :boolean, required: true
  attr :add_query, :string, required: true
  attr :add_selected, :list, required: true
  attr :catalog, :list, required: true
  attr :group, :map, required: true
  attr :member_profile_ids, :any, required: true

  def add_people_modal(assigns) do
    ~H"""
    <div
      :if={@add_modal_open?}
      class="fixed inset-0 z-50 flex items-start justify-center bg-black/50 p-6 sm:p-12"
      phx-window-keydown="close_add_modal"
      phx-key="escape"
    >
      <div class="flex max-h-full w-full max-w-[620px] flex-col rounded-lg bg-base-100 shadow-xl">
        <div class="p-6 pb-0">
          <h2 class="text-xl font-extrabold tracking-tight">
            Añadir personas a {@group.name}
          </h2>
          <p class="mt-2 text-sm text-base-content/70">
            Busca a quien ya existe en la iglesia. Si alguien está en otro grupo, añadirlo aquí lo
            mueve a este.
          </p>

          <div class="mt-4 flex items-center gap-2">
            <span class="text-xs font-semibold text-base-content/70">Añadir como</span>
            <button
              type="button"
              phx-click="set_add_kind"
              phx-value-kind="member"
              class={[
                "rounded-full px-3 py-1 text-xs font-semibold",
                (@add_kind == :member && "bg-primary text-primary-content") || "bg-base-200"
              ]}
            >
              Miembro
            </button>
            <button
              type="button"
              phx-click="set_add_kind"
              phx-value-kind="guest"
              class={[
                "rounded-full px-3 py-1 text-xs font-semibold",
                (@add_kind == :guest && "bg-primary text-primary-content") || "bg-base-200"
              ]}
            >
              Invitado
            </button>
          </div>

          <div :if={@add_selected != []} class="mt-4 flex flex-wrap gap-2">
            <button
              :for={s <- @add_selected}
              type="button"
              phx-click="toggle_add_select"
              phx-value-id={s.id}
              phx-value-name={s.name}
              class="inline-flex items-center gap-2 bg-neutral px-2.5 py-1.5 text-[13px] font-semibold text-neutral-content hover:bg-error hover:text-error-content"
            >
              {s.name} <span class="opacity-70">×</span>
            </button>
          </div>

          <form
            id="add-search-form"
            phx-change="add_search"
            phx-submit="add_search_submit"
            class="mt-4"
          >
            <input
              type="text"
              name="q"
              value={@add_query}
              autocomplete="off"
              phx-debounce="150"
              placeholder="Buscar por nombre"
              class="w-full rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 py-2.5 text-sm"
            />
          </form>
        </div>

        <div class="mt-4 min-h-[120px] flex-1 overflow-y-auto border-y border-base-300">
          <% results = GroupRoster.add_results(assigns) %>
          <div
            :if={match?({:empty_query, _}, results)}
            class="px-6 py-6 text-sm text-base-content/70"
          >
            Escribe para buscar entre las {elem(results, 1)} personas de la iglesia.
          </div>

          <div :if={match?({:no_results, _}, results)} class="px-6 py-6">
            <p class="text-sm text-base-content/80">
              No hay nadie llamado <strong>«{elem(results, 1)}»</strong> en la iglesia.
            </p>
            <button type="button" phx-click="add_create_new" class="btn btn-outline btn-sm mt-3.5">
              Crear persona nueva con ese nombre
            </button>
          </div>

          <div :if={match?({:results, _}, results)}>
            <div :for={r <- elem(results, 1)} class="border-b border-base-200 last:border-0">
              <button
                :if={!r.member?}
                type="button"
                phx-click="toggle_add_select"
                phx-value-id={r.id}
                phx-value-name={r.name}
                class="flex w-full items-center gap-3 px-6 py-2.5 text-left hover:bg-base-200"
              >
                <span class={[
                  "flex h-[19px] w-[19px] flex-none items-center justify-center border text-xs font-extrabold",
                  (r.selected? && "border-error bg-error text-error-content") ||
                    "border-base-content/70"
                ]}>
                  {if r.selected?, do: "✓"}
                </span>
                <span class="min-w-0 flex-1">
                  <span class="block text-sm font-semibold">{r.name}</span>
                  <span class="block text-xs text-base-content/70">{r.meta}</span>
                </span>
              </button>
              <div :if={r.member?} class="flex items-center gap-3 px-6 py-2.5 opacity-45">
                <span class="h-[19px] w-[19px] flex-none border border-base-content/40"></span>
                <span class="min-w-0 flex-1">
                  <span class="block text-sm font-semibold">{r.name}</span>
                  <span class="block text-xs text-base-content/70">Ya está en el grupo</span>
                </span>
              </div>
            </div>
          </div>
        </div>

        <div class="flex items-center gap-2.5 p-6">
          <button
            type="button"
            phx-click="confirm_add"
            disabled={@add_selected == []}
            class="btn btn-primary btn-sm"
          >
            {GroupRoster.add_cta(@add_selected)}
          </button>
          <button type="button" phx-click="close_add_modal" class="btn btn-outline btn-sm">
            Cancelar
          </button>
        </div>
      </div>
    </div>
    """
  end

  defp leadership_status(%{profile: %{user_id: user_id}} = m) when not is_nil(user_id),
    do: {:tag, access_label(m)}

  defp leadership_status(%{role: :leader}), do: {:alert, "Sin cuenta: no puede registrar"}

  defp leadership_status(_m), do: {:tag, "Sin cuenta"}

  defp access_label(%{profile: %{user_id: user_id}} = m) when not is_nil(user_id) do
    case m.role do
      :leader -> "Líder de grupo"
      :sub_leader -> "Sub-líder"
      :coordinator -> "Coordinador"
      _ -> "Con acceso"
    end
  end

  defp access_label(_), do: nil

  defp at_risk_date?(nil), do: true

  defp at_risk_date?(%Date{} = date), do: Date.diff(SgAdmin.LocalDate.today(), date) > 21

  defp can_approve?(membership, actor) do
    Groups.can_approve_membership?(actor, membership)
  end

  # single-source-of-truth for which action(s) a row's trailing cell shows.
  defp row_state(%{approval_status: :pending}), do: :pending

  defp row_state(%{kind: :guest}), do: :guest

  defp row_state(%{active: true}), do: :active

  defp row_state(_), do: :inactive
end
