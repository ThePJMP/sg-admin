defmodule SgAdminWeb.AdminPeopleLive do
  @moduledoc """
  Tabla de Personas (`/admin/personas`) — `design_handoff_admin` §3 · §4,
  PLAN.md Etapa 6. Toda persona es primero una ficha; el acceso al sistema
  se concede sobre esa ficha y no todas lo necesitan.

  La lista la maneja `Cinder.collection` (paginación, orden, búsqueda por
  nombre, con estado sincronizado en la URL vía `Cinder.UrlSync`). El eje
  Activos/Todos lo lleva el segmento propio y el param `?filtro=`. Las
  columnas derivadas se calculan por fila:

  - **Grupo / Red**: `SgAdminWeb.AdminPeopleHelpers.primary_group/1` sobre las
    membresías cargadas de cada fila, y la raíz del árbol recorriendo
    `parent_id` sobre `@groups_by_id`.
  - **Última asistencia**: el agregado `Profile.last_attendance_week`.
  - **Acceso**: `AdminPeopleHelpers.access/2`.
  - **Estado**: `Duplicado` (misma huella de teléfono que otra ficha activa,
    vía `@duplicate_partners`) o `Archivada`.

  "Abrir" va al perfil (`/profiles/:id`); "Comparar" a la fusión de duplicados.
  """
  use SgAdminWeb, :live_view
  use Cinder.UrlSync

  require Ash.Query

  alias SgAdmin.Accounts
  alias SgAdmin.Accounts.Profile
  alias SgAdmin.Groups.{Group, Membership}
  alias SgAdminWeb.AdminPeopleHelpers, as: H
  alias SgAdminWeb.Helpers.EsDate

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     assign(socket,
       page_title: "Personas",
       segment: :activos,
       groups_by_id: %{},
       duplicate_partners: %{},
       url_state: false
     )}
  end

  @impl true
  def handle_params(params, uri, socket) do
    socket = Cinder.UrlSync.handle_params(params, uri, socket)
    segment = if params["filtro"] == "todos", do: :todos, else: :activos
    actor = socket.assigns.current_user

    {:noreply,
     socket
     |> assign(:segment, segment)
     |> assign(:collection_query, people_query(segment, actor))
     |> assign_page_context(actor)}
  end

  defp people_query(:todos, actor),
    do: Ash.Query.for_read(Profile, :all_including_archived, %{}, actor: actor)

  defp people_query(:activos, actor),
    do: Ash.Query.for_read(Profile, :read, %{}, actor: actor)

  defp assign_page_context(socket, actor) do
    assign(socket,
      groups_by_id: groups_by_id(actor),
      duplicate_partners: duplicate_partners(actor)
    )
  end

  defp groups_by_id(actor) do
    Group
    |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
    |> Ash.read!()
    |> Map.new(&{&1.id, &1})
  end

  # `%{profile_id => partner_id}` for active fichas sharing a normalized phone
  # (same fingerprint as SystemHealth). Cheap: one read of id+phone.
  defp duplicate_partners(actor) do
    Profile
    |> Ash.Query.for_read(:read, %{}, actor: actor)
    |> Ash.Query.select([:id, :phone])
    |> Ash.read!()
    |> Enum.filter(&normalized_phone(&1.phone))
    |> Enum.group_by(&normalized_phone(&1.phone))
    |> Enum.filter(fn {_phone, matches} -> length(matches) > 1 end)
    |> Enum.flat_map(fn {_phone, matches} ->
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

  # Memberships loaded per visible row, already filtered to active + approved.
  defp membership_load do
    Membership
    |> Ash.Query.filter(active == true and approval_status == :approved)
    |> Ash.Query.load(group: :group_type)
  end

  @impl true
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

    case socket.assigns.segment do
      :todos ->
        profile = Ash.get!(Profile, id, actor: actor, action: :all_including_archived)

        if profile.archived_at,
          do: Accounts.unarchive_profile!(profile, actor: actor),
          else: Accounts.archive_profile!(profile, actor: actor)

      :activos ->
        Accounts.archive_profile!(Ash.get!(Profile, id, actor: actor), actor: actor)
    end

    {:noreply,
     socket
     |> assign_page_context(actor)
     |> Cinder.Refresh.refresh_table("admin-people")}
  end

  # --- per-row derivation --------------------------------------------

  defp primary_group(profile), do: H.primary_group(memberships(profile))

  defp memberships(%{memberships: m}) when is_list(m), do: m
  defp memberships(_), do: []

  defp red_name(nil, _by_id), do: nil
  defp red_name(%{parent_id: nil}, _by_id), do: nil
  defp red_name(group, by_id), do: root(group, by_id, 0) |> then(&(&1 && &1.name))

  defp root(%{parent_id: nil} = group, _by_id, _hops), do: group
  defp root(group, _by_id, hops) when hops >= 10, do: group

  defp root(%{parent_id: parent_id}, by_id, hops) do
    case Map.get(by_id, parent_id) do
      nil -> nil
      parent -> root(parent, by_id, hops + 1)
    end
  end

  defp attendance_label(nil), do: "Nunca"
  defp attendance_label(%Date{} = date), do: "#{EsDate.short(date)} #{date.year}"

  defp access_pill(:none), do: {:plain, "Sin acceso"}
  defp access_pill({:role, label}), do: {:tag, label}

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

      <div class="mb-4">
        <.admin_segment segment={@segment} base_path="/admin/personas" url_state={@url_state} />
      </div>

      <Cinder.collection
        id="admin-people"
        query={@collection_query}
        actor={@current_user}
        url_state={@url_state}
        page_size={[default: 25, options: [25, 50, 100]]}
        query_opts={[load: [:user, :last_attendance_week, memberships: membership_load()]]}
      >
        <:col :let={profile} field="name" label="Nombre" sort search class="font-semibold">
          {profile.name}
        </:col>
        <:col :let={profile} label="Grupo">
          <% group = primary_group(profile) %>
          <.admin_pill :if={group} kind={:plain}>{group.name}</.admin_pill>
          <.admin_pill :if={!group} kind={:alert}>Sin grupo</.admin_pill>
        </:col>
        <:col :let={profile} label="Red" class="text-base-content/70">
          {red_name(primary_group(profile), @groups_by_id) || "—"}
        </:col>
        <:col
          :let={profile}
          field="last_attendance_week"
          label="Última asistencia"
          sort
          filter={[type: :date_range]}
          class="text-base-content/70"
        >
          {attendance_label(profile.last_attendance_week)}
        </:col>
        <:col :let={profile} label="Acceso">
          <% {kind, text} = access_pill(H.access(profile.user, memberships(profile))) %>
          <.admin_pill kind={kind}>{text}</.admin_pill>
        </:col>
        <:col :let={profile} label="Estado">
          <.admin_pill :if={Map.has_key?(@duplicate_partners, profile.id)} kind={:alert}>
            Duplicado
          </.admin_pill>
          <.admin_pill
            :if={!Map.has_key?(@duplicate_partners, profile.id) && profile.archived_at}
            kind={:alert}
          >
            Archivada
          </.admin_pill>
          <.admin_pill
            :if={!Map.has_key?(@duplicate_partners, profile.id) && !profile.archived_at}
            kind={:plain}
          >
            Activa
          </.admin_pill>
        </:col>
        <:col :let={profile} label="">
          <div class="flex items-center justify-end gap-3 whitespace-nowrap">
            <.link
              :if={@duplicate_partners[profile.id]}
              navigate={~p"/admin/personas/fusionar/#{profile.id}/#{@duplicate_partners[profile.id]}"}
              class="link link-hover text-sm font-semibold text-primary"
            >
              Comparar
            </.link>
            <.admin_row_actions
              id={profile.id}
              open_href={~p"/profiles/#{profile.id}"}
              archived?={!!profile.archived_at}
              on_toggle_archive="toggle_archive"
              confirm={
                if profile.archived_at,
                  do:
                    "¿Restaurar la ficha de #{profile.name}? Si tiene usuario, se le restaura el acceso.",
                  else:
                    "¿Archivar la ficha de #{profile.name}? Sale de las listas activas y deja de contar en promedios; si tiene usuario, se le suspende el acceso. El historial permanece."
              }
            />
          </div>
        </:col>
        <:empty :let={ctx}>
          <p class="py-8 text-center text-sm text-base-content/60">
            {if ctx.filtered?,
              do: "Nadie coincide con esta búsqueda.",
              else: "Todavía no hay fichas."}
          </p>
        </:empty>
      </Cinder.collection>

      <p class="mt-3 text-xs text-base-content/50">
        Dos fichas con el mismo teléfono se marcan
        <span class="font-semibold text-error">Duplicado</span>
        y esperan revisión antes de fusionar. Archivar conserva el historial de asistencia; borrar lo elimina.
      </p>
    </Layouts.admin>
    """
  end
end
