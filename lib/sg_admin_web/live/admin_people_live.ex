defmodule SgAdminWeb.AdminPeopleLive do
  @moduledoc """
  Tabla de Personas (`/admin/personas`) — `design_handoff_admin` §3 · §4,
  PLAN.md Etapa 6. Toda persona es primero una ficha; el acceso al sistema
  se concede sobre esa ficha y no todas lo necesitan.

  - **Grupo / Red**: el grupo activo y aprobado de la persona y la raíz de
    su árbol (la "red" no es una sección propia todavía — es el ancestro más
    alto del grupo). "Sin grupo" se marca en rojo: no entra en ningún
    promedio del Panel de red.
  - **Última asistencia**: la semana más reciente con marca `present` o
    `justified` en cualquier grupo.
  - **Acceso**: `Sin acceso` en texto plano cuando la ficha no tiene `User`
    (el caso normal, sin connotación de error); el rol como pastilla cuando
    lo tiene — `Administrador`, `Líder de red` o `Líder de grupo`, deducido
    de `Profile.admin` y de las membresías de liderazgo.
  - **Estado**: `Duplicado` (misma huella de teléfono que otra ficha, misma
    regla que `SystemHealth`) o `Archivada`.

  "Abrir" va al perfil (`/profiles/:id`). El alta de personas y la fusión de
  duplicados (§6) llegan en etapas posteriores.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Accounts
  alias SgAdmin.Accounts.Profile
  alias SgAdmin.Groups.{Attendance, Group, Membership}
  alias SgAdminWeb.Helpers.EsDate

  @leader_roles [:leader, :sub_leader, :coordinator]

  @impl true
  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Personas")}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    query = params["q"] || ""
    filter = if params["filtro"] == "todos", do: "todos", else: "activos"
    actor = socket.assigns.current_user

    action = if filter == "todos", do: :all_including_archived, else: :read

    profiles =
      Profile
      |> Ash.Query.for_read(action, %{}, actor: actor)
      |> Ash.Query.load(:user)
      |> Ash.read!()

    context = load_context(actor)

    rows =
      profiles
      |> Enum.map(&row(&1, context))
      |> Enum.filter(&matches?(&1, query))
      |> Enum.sort_by(& &1.name)

    {:noreply,
     assign(socket,
       rows: rows,
       total: total_count(actor),
       query: query,
       filter: filter
     )}
  end

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, push_patch(socket, to: people_path(q, socket.assigns.filter))}
  end

  def handle_event("filter", %{"filtro" => filtro}, socket) do
    {:noreply, push_patch(socket, to: people_path(socket.assigns.query, filtro))}
  end

  def handle_event("soon", _params, socket) do
    {:noreply,
     put_flash(
       socket,
       :info,
       "El alta de personas se diseña en una etapa posterior. Hoy se crean al añadirlas a un grupo o al invitar un usuario."
     )}
  end

  def handle_event("toggle_archive", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    if socket.assigns.filter == "todos" do
      profile = Ash.get!(Profile, id, actor: actor, action: :all_including_archived)

      if profile.archived_at do
        Accounts.unarchive_profile!(profile, actor: actor)
      else
        Accounts.archive_profile!(profile, actor: actor)
      end
    else
      Accounts.archive_profile!(Ash.get!(Profile, id, actor: actor), actor: actor)
    end

    {:noreply, push_patch(socket, to: people_path(socket.assigns.query, socket.assigns.filter))}
  end

  # --- data ----------------------------------------------------------

  defp load_context(actor) do
    groups =
      Group
      |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
      |> Ash.Query.load(:group_type)
      |> Ash.read!()

    group_by_id = Map.new(groups, &{&1.id, &1})

    memberships =
      Membership
      |> Ash.Query.filter(active == true and approval_status == :approved)
      |> Ash.read!(authorize?: false)

    group_by_profile =
      memberships
      |> Enum.group_by(& &1.profile_id)
      |> Map.new(fn {profile_id, mships} ->
        primary =
          Enum.min_by(mships, fn m ->
            {(m.role in @leader_roles && 1) || 0,
             Map.get(group_by_id, m.group_id, %{name: ""}).name}
          end)

        {profile_id, Map.get(group_by_id, primary.group_id)}
      end)

    leads_by_profile =
      memberships
      |> Enum.filter(&(&1.role in @leader_roles))
      |> Enum.group_by(& &1.profile_id, & &1.group_id)

    %{
      group_by_id: group_by_id,
      group_by_profile: group_by_profile,
      leads_by_profile: leads_by_profile,
      last_attendance: last_attendance(),
      duplicate_partners: duplicate_partners(actor)
    }
  end

  # profile_id => most recent week with a present/justified mark, any group
  defp last_attendance do
    Attendance
    |> Ash.Query.filter(status in [:present, :justified])
    |> Ash.Query.load(:meeting)
    |> Ash.read!(authorize?: false)
    |> Enum.group_by(& &1.profile_id)
    |> Map.new(fn {profile_id, rows} ->
      {profile_id, rows |> Enum.map(& &1.meeting.week_date) |> Enum.max(Date)}
    end)
  end

  # Same fingerprint as SystemHealth: two active fichas sharing a normalized
  # phone. Returns `%{profile_id => partner_id}` so a row can link straight
  # to the merge screen (§6) against its duplicate. Archived fichas are out —
  # a resolved merge already parked one of the pair.
  defp duplicate_partners(actor) do
    Profile
    |> Ash.read!(actor: actor)
    |> Enum.filter(&normalized_phone(&1.phone))
    |> Enum.group_by(&normalized_phone(&1.phone))
    |> Enum.filter(fn {_phone, matches} -> length(matches) > 1 end)
    |> Enum.flat_map(fn {_phone, [_, _ | _] = matches} ->
      ids = Enum.map(matches, & &1.id)
      for id <- ids, do: {id, Enum.find(ids, &(&1 != id))}
    end)
    |> Map.new()
  end

  defp normalized_phone(nil), do: nil

  defp normalized_phone(phone) do
    case String.replace(phone, ~r/\D/, "") do
      "" -> nil
      digits -> digits
    end
  end

  defp row(profile, ctx) do
    group = Map.get(ctx.group_by_profile, profile.id)

    %{
      id: profile.id,
      name: profile.name,
      phone: profile.phone,
      archived?: !!profile.archived_at,
      duplicate_partner_id: Map.get(ctx.duplicate_partners, profile.id),
      duplicate?: Map.has_key?(ctx.duplicate_partners, profile.id),
      group_name: group && group.name,
      network_name: group && root_name(group, ctx.group_by_id),
      last_attendance: Map.get(ctx.last_attendance, profile.id),
      access: access(profile, ctx)
    }
  end

  # The "red": walk parent_id to the top of the tree. Networks aren't a
  # resource yet (README §11) — the root ancestor is the closest thing.
  defp root_name(group, group_by_id), do: root_name(group, group_by_id, 0)

  defp root_name(%{parent_id: nil} = group, _by_id, _hops), do: group.name
  defp root_name(group, _by_id, hops) when hops >= 10, do: group.name

  defp root_name(%{parent_id: parent_id} = group, by_id, hops) do
    case Map.get(by_id, parent_id) do
      nil -> group.name
      parent -> root_name(parent, by_id, hops + 1)
    end
  end

  defp access(%{user: nil}, _ctx), do: :none
  defp access(%{admin: true}, _ctx), do: {:role, "Administrador"}

  defp access(profile, ctx) do
    led_ids = Map.get(ctx.leads_by_profile, profile.id, [])

    cond do
      led_ids == [] ->
        {:role, "Con acceso"}

      Enum.any?(led_ids, &container_group?(Map.get(ctx.group_by_id, &1))) ->
        {:role, "Líder de red"}

      true ->
        {:role, "Líder de grupo"}
    end
  end

  # A "red/zona" is a container type: members live in its subgroups
  # (`shows_nested_members?`) rather than directly. No hardcoded type names.
  defp container_group?(nil), do: false

  defp container_group?(group) do
    settings = group.group_type && group.group_type.settings
    (settings && settings.shows_nested_members?) || false
  end

  defp matches?(_row, ""), do: true

  defp matches?(row, q) do
    haystack =
      [row.name, row.phone, row.group_name, row.network_name]
      |> Enum.reject(&is_nil/1)
      |> Enum.join(" ")
      |> String.downcase()

    String.contains?(haystack, String.downcase(q))
  end

  defp people_path(query, filter) do
    params = Enum.reject([q: query, filtro: filter], fn {_, v} -> v in [nil, "", "activos"] end)
    if params == [], do: ~p"/admin/personas", else: ~p"/admin/personas?#{params}"
  end

  defp total_count(actor),
    do: Ash.count!(Profile, actor: actor, action: :all_including_archived)

  defp attendance_label(nil), do: "Nunca"
  defp attendance_label(%Date{} = date), do: "#{EsDate.short(date)} #{date.year}"

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      badges={@admin_health.badges}
      active={:people}
      page_title="Personas"
      subtitle="Toda persona es primero una ficha. El acceso al sistema se concede sobre esa ficha, y no todas lo necesitan."
    >
      <:primary_action>
        <button type="button" phx-click="soon" class="btn btn-primary btn-sm">
          Nueva persona
        </button>
      </:primary_action>

      <.admin_toolbar
        query={@query}
        filter={@filter}
        placeholder="Buscar por nombre o teléfono"
        count={length(@rows)}
        total={@total}
      />

      <div class="mt-4 overflow-x-auto rounded-lg border border-base-300 bg-base-100">
        <table class="w-full min-w-[820px] text-[13px]">
          <thead>
            <tr class="text-[11px] font-semibold text-base-content/60 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-3 [&>th]:py-2.5 [&>th:first-child]:pl-4">
              <th class="text-left">Nombre</th>
              <th class="text-left">Grupo</th>
              <th class="text-left">Red</th>
              <th class="text-left">Última asistencia</th>
              <th class="text-left">Acceso</th>
              <th class="text-left">Estado</th>
              <th></th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={row <- @rows}
              class="[&>td]:border-b [&>td]:border-base-200 [&>td]:px-3 [&>td]:py-2.5 [&>td:first-child]:pl-4 last:[&>td]:border-0"
            >
              <td class="font-semibold">{row.name}</td>
              <td>
                <.admin_pill :if={row.group_name} kind={:plain}>{row.group_name}</.admin_pill>
                <.admin_pill :if={!row.group_name} kind={:alert}>Sin grupo</.admin_pill>
              </td>
              <td class="text-base-content/70">{row.network_name || "—"}</td>
              <td class="text-base-content/70">{attendance_label(row.last_attendance)}</td>
              <td>
                <% {kind, text} = access_pill(row.access) %>
                <.admin_pill kind={kind}>{text}</.admin_pill>
              </td>
              <td>
                <.admin_pill :if={row.duplicate?} kind={:alert}>Duplicado</.admin_pill>
                <.admin_pill :if={!row.duplicate? && row.archived?} kind={:alert}>
                  Archivada
                </.admin_pill>
                <.admin_pill :if={!row.duplicate? && !row.archived?} kind={:plain}>
                  Activa
                </.admin_pill>
              </td>
              <td class="whitespace-nowrap text-right">
                <.link
                  :if={row.duplicate_partner_id}
                  navigate={~p"/admin/personas/fusionar/#{row.id}/#{row.duplicate_partner_id}"}
                  class="link link-hover mr-3 text-sm font-semibold text-primary"
                >
                  Comparar
                </.link>
                <.admin_row_actions
                  id={row.id}
                  open_href={~p"/profiles/#{row.id}"}
                  archived?={row.archived?}
                  on_toggle_archive="toggle_archive"
                  confirm={
                    if row.archived?,
                      do:
                        "¿Restaurar la ficha de #{row.name}? Si tiene usuario, se le restaura el acceso.",
                      else:
                        "¿Archivar la ficha de #{row.name}? Sale de las listas activas y deja de contar en promedios; si tiene usuario, se le suspende el acceso. El historial permanece."
                  }
                />
              </td>
            </tr>
          </tbody>
        </table>
        <p :if={@rows == []} class="px-4 py-8 text-center text-sm text-base-content/60">
          Nadie coincide con esta búsqueda.
        </p>
      </div>

      <p class="mt-3 text-xs text-base-content/50">
        Dos fichas con el mismo teléfono se marcan
        <span class="font-semibold text-error">Duplicado</span>
        y esperan revisión antes de fusionar. Archivar conserva el historial de asistencia; borrar lo elimina.
      </p>
    </Layouts.admin>
    """
  end

  defp access_pill(:none), do: {:plain, "Sin acceso"}
  defp access_pill({:role, label}), do: {:tag, label}
end
