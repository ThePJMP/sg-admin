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

  El nombre enlaza al perfil (`/profiles/:id`); "Comparar" a la fusión de duplicados.

  "Nueva persona" (§4, PLAN.md Etapa 12) abre un modal que **busca primero**:
  el botón "Crear ficha de «X»" solo aparece cuando la búsqueda no devuelve
  nada. Crear una ficha suelta es como nace la mitad de los duplicados.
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
       url_state: false,
       new_open?: false,
       new_query: "",
       new_catalog: []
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
  def handle_event("open_new", _params, socket) do
    {:noreply,
     assign(socket,
       new_open?: true,
       new_query: "",
       new_catalog: people_catalog(socket.assigns.current_user)
     )}
  end

  def handle_event("close_new", _params, socket) do
    {:noreply, assign(socket, new_open?: false, new_query: "")}
  end

  def handle_event("new_search", %{"q" => q}, socket) do
    {:noreply, assign(socket, new_query: q)}
  end

  def handle_event("new_create", _params, socket) do
    actor = socket.assigns.current_user
    {first, last} = split_name(String.trim(socket.assigns.new_query))

    case Accounts.create_roster_member(
           %{first_name: first, paternal_last_name: (last == "" && nil) || last},
           actor: actor
         ) do
      {:ok, profile} ->
        {:noreply, push_navigate(socket, to: ~p"/profiles/#{profile.id}")}

      {:error, _} ->
        {:noreply, put_flash(socket, :error, "No se pudo crear la ficha.")}
    end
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

  # --- alta modal ---------------------------------------------------

  # Every ficha with the line that tells two homonyms apart: current group,
  # or "Sin grupo".
  defp people_catalog(actor) do
    group_by_profile =
      Membership
      |> Ash.Query.filter(active == true and approval_status == :approved)
      |> Ash.Query.load(:group)
      |> Ash.read!(authorize?: false)
      |> Map.new(&{&1.profile_id, &1.group.name})

    Profile
    |> Ash.read!(actor: actor)
    |> Enum.map(fn p ->
      %{
        id: p.id,
        name: p.name,
        norm: norm(p.name),
        meta: Map.get(group_by_profile, p.id, "Sin grupo")
      }
    end)
    |> Enum.sort_by(& &1.name)
  end

  defp norm(string) do
    string
    |> String.normalize(:nfd)
    |> String.replace(~r/[\x{0300}-\x{036f}]/u, "")
    |> String.downcase()
  end

  defp split_name(name) do
    case String.split(name, " ", parts: 2) do
      [first] -> {first, ""}
      [first, rest] -> {first, rest}
    end
  end

  defp new_results(_catalog, ""), do: []

  defp new_results(catalog, query) do
    q = norm(String.trim(query))
    Enum.filter(catalog, &String.contains?(&1.norm, q))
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
        <button type="button" phx-click="open_new" class="btn btn-primary btn-sm">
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
          <.admin_name_link navigate={~p"/profiles/#{profile.id}"}>{profile.name}</.admin_name_link>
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

      <div
        :if={@new_open?}
        class="fixed inset-0 z-50 flex items-start justify-center bg-black/50 p-6 sm:p-12"
        phx-window-keydown="close_new"
        phx-key="escape"
      >
        <div class="flex max-h-full w-full max-w-[560px] flex-col rounded-lg bg-base-100 shadow-xl">
          <div class="p-6 pb-0">
            <h2 class="text-xl font-extrabold tracking-tight">Nueva persona</h2>
            <p class="mt-2 text-sm text-base-content/70">
              Busca primero: la mitad de los duplicados nacen de crear una ficha que ya existía.
            </p>
            <form id="new-person-search" phx-change="new_search" class="mt-4">
              <input
                type="text"
                name="q"
                value={@new_query}
                autocomplete="off"
                phx-debounce="150"
                placeholder="Buscar por nombre"
                class="w-full rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 py-2.5 text-sm"
              />
            </form>
          </div>

          <div class="mt-4 min-h-[120px] flex-1 overflow-y-auto border-y border-base-300">
            <% results = new_results(@new_catalog, @new_query) %>
            <p :if={@new_query == ""} class="px-6 py-6 text-sm text-base-content/60">
              Escribe para buscar entre las {length(@new_catalog)} fichas de la iglesia.
            </p>
            <div :if={@new_query != "" && results == []} class="px-6 py-6">
              <p class="text-sm text-base-content/80">
                No hay nadie llamado <strong>«{String.trim(@new_query)}»</strong> en la iglesia.
              </p>
              <button
                type="button"
                phx-click="new_create"
                class="btn btn-primary btn-sm mt-3.5"
              >
                Crear ficha de «{String.trim(@new_query)}»
              </button>
            </div>
            <.link
              :for={r <- results}
              navigate={~p"/profiles/#{r.id}"}
              class="block border-b border-base-200 px-6 py-2.5 last:border-0 hover:bg-base-200"
            >
              <span class="block text-sm font-semibold">{r.name}</span>
              <span class="block text-xs text-base-content/60">{r.meta}</span>
            </.link>
          </div>

          <div class="p-6">
            <button type="button" phx-click="close_new" class="btn btn-outline btn-sm">
              Cerrar
            </button>
          </div>
        </div>
      </div>
    </Layouts.admin>
    """
  end
end
