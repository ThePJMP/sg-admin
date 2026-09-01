defmodule SgAdminWeb.AdminGroupLive do
  @moduledoc """
  Detalle de un grupo (`/admin/grupos/:id`) — `design_handoff_admin` §
  "Detalle de grupo", PLAN.md Etapa 4b. Quién lo lidera y quién lo compone:
  el tipo decide a qué eventos responde, el grupo solo decide quién está
  dentro. Estilo DaisyUI como el resto del panel, no las reglas de 2px del
  mockup.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.Groups

  alias SgAdmin.Groups.{
    Attendance,
    AttendanceAlerts,
    Event,
    Group,
    GroupType,
    Meeting,
    Membership
  }

  alias SgAdminWeb.Helpers.EsDate

  @impl true
  def mount(%{"id" => id}, _session, socket) do
    {:ok, socket |> assign(group_id: id, changing_leader?: false) |> load()}
  end

  defp load(socket) do
    actor = socket.assigns.current_user
    id = socket.assigns.group_id

    group =
      Group
      |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
      |> Ash.Query.filter(id == ^id)
      |> Ash.Query.load([:group_type, :parent])
      |> Ash.read_one!()

    memberships =
      Membership
      |> Ash.Query.filter(group_id == ^id and approval_status == :approved and active == true)
      |> Ash.Query.load(profile: [:user])
      |> Ash.read!(actor: actor, authorize?: false)
      |> Enum.sort_by(&{&1.role != :leader, &1.profile.name})

    leader = Enum.find(memberships, &(&1.role == :leader))

    type_options =
      GroupType
      |> Ash.Query.filter(organization_id == ^group.organization_id)
      |> Ash.read!(actor: actor)
      |> Enum.sort_by(& &1.name)

    red_options =
      Group
      |> Ash.Query.filter(organization_id == ^group.organization_id and is_nil(parent_id))
      |> Ash.read!(actor: actor)
      |> Enum.reject(&(&1.id == id))
      |> Enum.sort_by(& &1.name)

    reporting_events =
      if group.group_type_id do
        Event
        |> Ash.Query.filter(reporting_group_type_id == ^group.group_type_id)
        |> Ash.read!(actor: actor)
        |> Enum.map(&(&1.title || "Evento"))
        |> Enum.sort()
      else
        []
      end

    non_members =
      Profile
      |> Ash.read!(actor: actor)
      |> Enum.reject(fn p -> Enum.any?(memberships, &(&1.profile_id == p.id)) end)
      |> Enum.sort_by(& &1.name)

    socket
    |> assign(
      page_title: group.name,
      group: group,
      memberships: memberships,
      leader: leader,
      type_options: type_options,
      red_options: red_options,
      reporting_events: reporting_events,
      non_members: non_members,
      last_attendance: last_attendance(id),
      registro: registro(id, memberships),
      form:
        to_form(%{
          "name" => group.name,
          "group_type_id" => group.group_type_id,
          "parent_id" => group.parent_id
        })
    )
  end

  # profile_id => most recent week with a present/justified mark in this group
  defp last_attendance(group_id) do
    Attendance
    |> Ash.Query.filter(meeting.group_id == ^group_id and status in [:present, :justified])
    |> Ash.Query.load(:meeting)
    |> Ash.read!(authorize?: false)
    |> Enum.group_by(& &1.profile_id)
    |> Map.new(fn {profile_id, rows} ->
      {profile_id, rows |> Enum.map(& &1.meeting.week_date) |> Enum.max(Date)}
    end)
  end

  defp registro(group_id, memberships) do
    anchor = Date.beginning_of_week(Date.utc_today())
    cutoff = Date.add(anchor, -7 * 6)

    weeks_with_meeting =
      Meeting
      |> Ash.Query.filter(group_id == ^group_id and week_date >= ^cutoff)
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.week_date)
      |> Enum.uniq()
      |> length()

    at_risk =
      AttendanceAlerts.for_groups([group_id]).alerts
      |> length()

    %{
      weeks_with_meeting: weeks_with_meeting,
      window: 6,
      active_people: memberships |> Enum.uniq_by(& &1.profile_id) |> length(),
      at_risk: at_risk
    }
  end

  @impl true
  def handle_event("save", %{"name" => name} = params, socket) do
    actor = socket.assigns.current_user

    attrs = %{
      name: name,
      group_type_id: blank(params["group_type_id"]),
      parent_id: blank(params["parent_id"])
    }

    case Groups.update_group(socket.assigns.group, attrs, actor: actor) do
      {:ok, _} ->
        {:noreply, socket |> put_flash(:info, "Grupo guardado") |> load()}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo guardar: revisa el tipo y la red.")}
    end
  end

  def handle_event("toggle_change_leader", _params, socket) do
    {:noreply, assign(socket, changing_leader?: !socket.assigns.changing_leader?)}
  end

  def handle_event("set_leader", %{"membership_id" => ""}, socket), do: {:noreply, socket}

  def handle_event("set_leader", %{"membership_id" => membership_id}, socket) do
    actor = socket.assigns.current_user

    for m <- socket.assigns.memberships, m.role == :leader and m.id != membership_id do
      Groups.update_membership!(m, %{role: :member}, actor: actor)
    end

    new_leader = Enum.find(socket.assigns.memberships, &(&1.id == membership_id))
    Groups.update_membership!(new_leader, %{role: :leader}, actor: actor)

    {:noreply,
     socket
     |> assign(changing_leader?: false)
     |> put_flash(:info, "Líder actualizado")
     |> load()}
  end

  def handle_event("remove_member", %{"id" => membership_id}, socket) do
    actor = socket.assigns.current_user
    membership = Enum.find(socket.assigns.memberships, &(&1.id == membership_id))
    Groups.update_membership!(membership, %{active: false}, actor: actor)

    {:noreply, socket |> put_flash(:info, "Persona sacada del grupo") |> load()}
  end

  def handle_event("add_member", %{"profile_id" => profile_id, "new_name" => new_name}, socket) do
    actor = socket.assigns.current_user

    profile_id =
      cond do
        profile_id != "" ->
          profile_id

        String.trim(new_name) != "" ->
          Profile
          |> Ash.Changeset.for_create(
            :create_roster_member,
            %{first_name: String.trim(new_name), paternal_last_name: ""},
            actor: actor
          )
          |> Ash.create!()
          |> Map.get(:id)

        true ->
          nil
      end

    if profile_id do
      Membership
      |> Ash.Changeset.for_create(
        :create,
        %{profile_id: profile_id, group_id: socket.assigns.group_id, role: :member},
        actor: actor
      )
      |> Ash.create!()

      {:noreply, socket |> put_flash(:info, "Persona añadida") |> load()}
    else
      {:noreply, socket}
    end
  end

  def handle_event("archive", _params, socket) do
    Groups.destroy_group!(socket.assigns.group, actor: socket.assigns.current_user)
    {:noreply, push_navigate(socket, to: ~p"/admin/grupos")}
  end

  def handle_event("unarchive", _params, socket) do
    Groups.unarchive_group!(socket.assigns.group, actor: socket.assigns.current_user)
    {:noreply, socket |> put_flash(:info, "Grupo restaurado") |> load()}
  end

  def handle_event("delete", _params, socket) do
    Groups.delete_group_permanently!(socket.assigns.group, actor: socket.assigns.current_user)
    {:noreply, push_navigate(socket, to: ~p"/admin/grupos")}
  end

  defp blank(""), do: nil
  defp blank(v), do: v

  defp access_label(%{profile: %{user: %{id: _}}} = m) do
    case m.role do
      :leader -> "Líder de grupo"
      :sub_leader -> "Sub-líder"
      :coordinator -> "Coordinador"
      _ -> "Con acceso"
    end
  end

  defp access_label(_), do: nil

  defp at_risk_date?(nil), do: true

  defp at_risk_date?(%Date{} = date),
    do: Date.diff(Date.utc_today(), date) > 21

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      badges={@admin_health.badges}
      active={:groups}
      back={~p"/admin/grupos"}
      back_label="Grupos y líderes"
      page_title={@group.name}
      subtitle="Quién lo lidera y quién lo compone. El tipo decide a qué eventos responde; el grupo solo decide quién está dentro."
    >
      <:primary_action>
        <button type="submit" form="group-form" class="btn btn-primary btn-sm">Guardar grupo</button>
      </:primary_action>

      <div
        :if={@group.archived_at}
        class="mb-5 flex flex-wrap items-center justify-between gap-3 rounded-lg border border-error/40 bg-error/10 px-4 py-3 text-sm text-error"
      >
        <span>Este grupo está archivado. No aparece en listas activas ni cuenta en promedios.</span>
        <button phx-click="unarchive" class="btn btn-outline btn-xs">Restaurar</button>
      </div>

      <div class="grid grid-cols-1 gap-6 lg:grid-cols-[minmax(0,1fr)_320px]">
        <div class="min-w-0 space-y-8">
          <form id="group-form" phx-submit="save" class="grid grid-cols-1 gap-4 sm:grid-cols-3">
            <label class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
                Nombre del grupo
              </span>
              <input
                name="name"
                value={@form.params["name"]}
                class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
              />
            </label>
            <label class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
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
            <label class="flex flex-col gap-1.5">
              <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
                Red
              </span>
              <select
                name="parent_id"
                class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm font-semibold"
              >
                <option value="">Sin red (grupo raíz)</option>
                <option
                  :for={red <- @red_options}
                  value={red.id}
                  selected={red.id == @group.parent_id}
                >
                  {red.name}
                </option>
              </select>
            </label>
          </form>

          <section>
            <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
              Líder
            </h3>
            <div class="mt-2 rounded-lg border border-base-300 bg-base-100 p-4">
              <div :if={@leader} class="flex flex-wrap items-center gap-3">
                <div class="min-w-[180px] flex-1">
                  <div class="text-base font-semibold">{@leader.profile.name}</div>
                  <div class="mt-0.5 text-xs text-base-content/60">
                    {(@leader.profile.user &&
                        "También es persona de este grupo · #{@leader.profile.user.email}") ||
                      "No es persona con acceso al sistema"}
                  </div>
                </div>
                <button phx-click="toggle_change_leader" class="btn btn-outline btn-xs">
                  Cambiar líder
                </button>
              </div>

              <div :if={!@leader} class="flex flex-wrap items-center justify-between gap-3">
                <span class="text-sm font-semibold text-error">Sin líder</span>
                <button phx-click="toggle_change_leader" class="btn btn-outline btn-xs">
                  Asignar líder
                </button>
              </div>

              <form
                :if={@changing_leader?}
                phx-submit="set_leader"
                class="mt-3 flex flex-wrap items-center gap-2 border-t border-base-200 pt-3"
              >
                <select name="membership_id" class="select select-sm flex-1">
                  <option value="">Selecciona una persona del grupo…</option>
                  <option :for={m <- @memberships} value={m.id}>{m.profile.name}</option>
                </select>
                <button type="submit" class="btn btn-primary btn-sm">Confirmar</button>
                <button type="button" phx-click="toggle_change_leader" class="btn btn-ghost btn-sm">
                  Cancelar
                </button>
              </form>
            </div>
          </section>

          <section>
            <div class="mb-2 flex flex-wrap items-end justify-between gap-3">
              <div>
                <h3 class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
                  Personas del grupo
                </h3>
                <p class="mt-1 max-w-[56ch] text-xs text-base-content/60">
                  Quiénes aparecen en la lista cuando este grupo toma asistencia. Sacar a alguien no
                  borra su historial: deja de contar desde la fecha del cambio.
                </p>
              </div>
            </div>

            <form phx-submit="add_member" class="mb-3 flex flex-wrap items-center gap-2">
              <select name="profile_id" class="select select-sm flex-1">
                <option value="">Añadir persona existente…</option>
                <option :for={p <- @non_members} value={p.id}>{p.name}</option>
              </select>
              <span class="text-xs text-base-content/50">o</span>
              <input
                name="new_name"
                placeholder="Nombre de una persona nueva"
                class="h-8 flex-1 rounded-[7px] border border-[#bab6b6] bg-base-100 px-2.5 text-[13px]"
              />
              <button type="submit" class="btn btn-primary btn-sm">Añadir</button>
            </form>

            <div class="overflow-x-auto rounded-lg border border-base-300 bg-base-100">
              <table class="w-full min-w-[520px] text-[13px]">
                <thead>
                  <tr class="text-[11px] font-semibold text-base-content/60 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-3 [&>th]:py-2.5 [&>th:first-child]:pl-4">
                    <th class="text-left">Nombre</th>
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
                      <div class="font-semibold">{m.profile.name}</div>
                      <div class="mt-0.5 text-xs text-base-content/50">
                        Desde {EsDate.short(DateTime.to_date(m.inserted_at))}
                      </div>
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
                      <.link
                        navigate={~p"/profiles/#{m.profile_id}"}
                        class="link link-hover text-sm font-semibold"
                      >
                        Abrir
                      </.link>
                      <button
                        phx-click="remove_member"
                        phx-value-id={m.id}
                        data-confirm={"¿Sacar a #{m.profile.name} del grupo?"}
                        class="link link-hover ml-3 text-sm text-base-content/60"
                      >
                        Sacar
                      </button>
                    </td>
                  </tr>
                  <tr :if={@memberships == []}>
                    <td colspan="4" class="px-4 py-8 text-center text-sm text-base-content/60">
                      Nadie en el grupo todavía.
                    </td>
                  </tr>
                </tbody>
              </table>
            </div>
          </section>
        </div>

        <aside class="space-y-5">
          <div class="rounded-lg border border-base-300 bg-base-100 p-4">
            <div class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
              Eventos que reporta
            </div>
            <p class="mt-2 text-xs text-base-content/60">
              Lo decide el tipo <strong class="text-base-content">{(@group.group_type && @group.group_type.name) || "—"}</strong>, no el grupo. Para cambiarlo hay que editar el tipo.
            </p>
            <div class="mt-3 flex flex-col gap-2">
              <div
                :for={name <- @reporting_events}
                class="rounded-[7px] border border-base-300 px-3 py-2 text-[13px] font-semibold text-base-content/70"
              >
                {name}
              </div>
              <p :if={@reporting_events == []} class="text-xs text-base-content/50">
                Este tipo no reporta ningún evento.
              </p>
            </div>
            <.link
              :if={@group.group_type_id}
              navigate={~p"/admin/group-types/#{@group.organization_id}"}
              class="btn btn-outline btn-sm mt-3 w-full"
            >
              Editar tipo {@group.group_type && @group.group_type.name}
            </.link>
          </div>

          <div class="rounded-lg border border-base-300 bg-base-100 p-4">
            <div class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
              Registro
            </div>
            <div class="mt-2 text-4xl font-extrabold tracking-tight tabular-nums">
              {@registro.weeks_with_meeting}/{@registro.window}
            </div>
            <div class="mt-0.5 text-xs text-base-content/60">
              de las últimas {@registro.window} semanas con registro
            </div>
            <div class="my-4 h-px bg-base-200"></div>
            <dl class="grid grid-cols-[auto_1fr] gap-x-4 gap-y-2 text-[13px]">
              <dt class="text-base-content/60">Personas activas</dt>
              <dd class="font-semibold">{@registro.active_people}</dd>
              <dt class="text-base-content/60">En riesgo hoy</dt>
              <dd class="font-semibold">{@registro.at_risk}</dd>
            </dl>
            <p class="mt-3 text-xs text-base-content/50">
              Los porcentajes de asistencia viven en el Panel de red, acotados a un evento.
            </p>
          </div>

          <div class="rounded-lg border border-error/40 bg-base-100 p-4">
            <div class="mb-2 text-[11px] font-semibold uppercase tracking-wide text-error">
              Zona destructiva
            </div>
            <button
              :if={!@group.archived_at}
              phx-click="archive"
              data-confirm={"¿Archivar #{@group.name} y todo su subárbol? El historial permanece y se puede restaurar."}
              class="btn btn-outline btn-sm w-full"
            >
              Archivar grupo
            </button>
            <button
              phx-click="delete"
              data-confirm={"Escribe para confirmar en tu cabeza: se borran #{@group.name}, sus miembros y su historial de asistencia. No se puede deshacer."}
              class="btn btn-outline btn-error btn-sm mt-2 w-full"
            >
              Borrar definitivamente
            </button>
          </div>
        </aside>
      </div>
    </Layouts.admin>
    """
  end
end
