defmodule SgAdminWeb.AdminUsersLive do
  @moduledoc """
  Tabla de Usuarios y roles (`/admin/users`) — `design_handoff_admin` §3 · §4,
  PLAN.md Etapa 6. Un usuario es una credencial de acceso que se cuelga de
  una ficha de persona: el líder que registra asistencia también es alguien
  a quien se le registra.

  La tabla la maneja `Cinder.collection` sobre `User` (no `Profile`), con
  estado sincronizado en la URL vía `Cinder.UrlSync`, para poder mostrar el
  caso señalado del §4: un `User` **sin** ficha vinculada. `User` no es
  archival en esta vista, así que no hay segmento Activos/Todos.
  Rol, Alcance y Persona vinculada se derivan por fila de
  `SgAdminWeb.AdminPeopleHelpers`.

  **Invitar usuario** abre un modal que ofrece *primero* vincular una ficha
  existente antes de crear una nueva. El alta llama a
  `SgAdmin.Accounts.invite_user/3`, que además envía el enlace mágico.
  """
  use SgAdminWeb, :live_view
  use Cinder.UrlSync

  require Ash.Query

  alias SgAdmin.Accounts
  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.Membership
  alias SgAdminWeb.AdminPeopleHelpers, as: H
  alias SgAdminWeb.Helpers.EsDate

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Usuarios y roles", invite_open?: false, url_state: false)
     |> assign(
       collection_query: Ash.Query.for_read(User, :read, %{}, actor: socket.assigns.current_user)
     )
     |> assign_linkable()
     |> reset_invite()}
  end

  @impl true
  def handle_params(params, uri, socket) do
    {:noreply, Cinder.UrlSync.handle_params(params, uri, socket)}
  end

  # `use Cinder.UrlSync` installs a `handle_info` clause, which makes any
  # unmatched message crash the LiveView. Swoosh's test adapter echoes
  # `{:email, _}` back to the process that called `deliver` (this LiveView,
  # during `invite_submit`) — drop it.
  @impl true
  def handle_info({:email, _email}, socket), do: {:noreply, socket}

  defp assign_linkable(socket) do
    assign(socket, linkable: linkable_profiles(socket.assigns.current_user))
  end

  defp membership_load do
    Membership
    |> Ash.Query.filter(active == true and approval_status == :approved)
    |> Ash.Query.load(group: :group_type)
  end

  # Custom filter (`<:filter fn>`): fires only when the checkbox is checked.
  defp filter_no_profile(query, _config), do: Ash.Query.filter(query, not exists(profile, true))

  # --- per-row derivation ------------------------------------------

  defp profile_of(%{profile: %Profile{} = profile}), do: profile
  defp profile_of(_), do: nil

  defp memberships_of(user) do
    case profile_of(user) do
      %{memberships: m} when is_list(m) -> m
      _ -> []
    end
  end

  defp display_name(user) do
    case profile_of(user) do
      %{name: name} -> name
      _ -> to_string(user.email)
    end
  end

  defp linked_label(user) do
    case profile_of(user) do
      nil ->
        nil

      profile ->
        case H.primary_group(memberships_of(user)) do
          nil -> "#{profile.name} · Sin grupo"
          group -> "#{profile.name} · #{group.name}"
        end
    end
  end

  defp last_access_label(nil), do: {:alert, "Nunca"}

  defp last_access_label(%DateTime{} = at) do
    date = DateTime.to_date(at)
    time = Calendar.strftime(at, "%H:%M")
    today = Date.utc_today()

    label =
      cond do
        date == today -> "hoy, #{time}"
        Date.diff(today, date) == 1 -> "ayer, #{time}"
        true -> "#{EsDate.short(date)} #{date.year}"
      end

    {:plain, label}
  end

  defp linkable_profiles(actor) do
    Profile
    |> Ash.Query.filter(is_nil(user_id))
    |> Ash.read!(actor: actor)
    |> Enum.map(&%{id: &1.id, name: &1.name, norm: norm(&1.name)})
    |> Enum.sort_by(& &1.name)
  end

  defp norm(string) do
    string
    |> String.normalize(:nfd)
    |> String.replace(~r/[\x{0300}-\x{036f}]/u, "")
    |> String.downcase()
  end

  # --- events ------------------------------------------------------

  @impl true
  def handle_event("open_invite", _params, socket) do
    {:noreply, socket |> reset_invite() |> assign(invite_open?: true)}
  end

  def handle_event("close_invite", _params, socket) do
    {:noreply, assign(socket, invite_open?: false)}
  end

  def handle_event("invite_change", params, socket) do
    {:noreply,
     assign(socket,
       invite_email: params["email"] || "",
       invite_person_q: params["persona_q"] || ""
     )}
  end

  def handle_event("invite_link_existing", %{"id" => id}, socket) do
    {:noreply, assign(socket, invite_link: {:existing, id})}
  end

  def handle_event("invite_link_new", _params, socket) do
    {:noreply, assign(socket, invite_link: :new)}
  end

  def handle_event("invite_link_none", _params, socket) do
    {:noreply, assign(socket, invite_link: :none)}
  end

  def handle_event("invite_submit", params, socket) do
    actor = socket.assigns.current_user
    email = String.trim(params["email"] || "")

    link =
      case socket.assigns.invite_link do
        {:existing, id} ->
          {:existing, id}

        :none ->
          :none

        :new ->
          {:new, %{first_name: params["first_name"], paternal_last_name: params["last_name"]}}
      end

    case invite(email, link, actor) do
      {:ok, _user} ->
        {:noreply,
         socket
         |> assign(invite_open?: false)
         |> put_flash(:info, "Invitación enviada a #{email}. El enlace mágico llega por correo.")
         |> reset_invite()
         |> assign_linkable()
         |> Cinder.Refresh.refresh_table("admin-users")}

      {:error, message} ->
        {:noreply, put_flash(socket, :error, message)}
    end
  end

  defp invite("", _link, _actor), do: {:error, "Escribe un correo para invitar."}

  defp invite(_email, {:new, %{first_name: fn_, paternal_last_name: ln}}, _actor)
       when fn_ in [nil, ""] or ln in [nil, ""] do
    {:error, "La ficha nueva necesita nombre y apellido."}
  end

  defp invite(email, link, actor) do
    case Accounts.invite_user(email, link, actor: actor) do
      {:ok, user} -> {:ok, user}
      {:error, %Ash.Error.Invalid{}} -> {:error, "Ese correo no es válido o ya tiene una ficha."}
      {:error, _} -> {:error, "No se pudo invitar. Revisa el correo."}
    end
  end

  defp reset_invite(socket) do
    assign(socket,
      invite_email: "",
      invite_person_q: "",
      invite_link: :unset
    )
  end

  # --- rendering helpers ------------------------------------------

  defp invite_results(%{invite_person_q: q} = _assigns, _linkable) when q == "", do: []

  defp invite_results(assigns, linkable) do
    q = norm(String.trim(assigns.invite_person_q))
    Enum.filter(linkable, &String.contains?(&1.norm, q))
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      badges={@admin_health.badges}
      active={:users}
      page_title="Usuarios y roles"
      subtitle="Quién entra al sistema y hasta dónde ve. Un usuario se cuelga de una ficha de persona."
    >
      <:primary_action>
        <button type="button" phx-click="open_invite" class="btn btn-primary btn-sm">
          Invitar usuario
        </button>
      </:primary_action>

      <Cinder.collection
        id="admin-users"
        query={@collection_query}
        actor={@current_user}
        url_state={@url_state}
        page_size={[default: 25, options: [25, 50, 100]]}
        query_opts={[load: [profile: [memberships: membership_load()]]]}
      >
        <:col :let={user} field="profile.name" label="Usuario" sort search class="font-semibold">
          {display_name(user)}
          <span :if={user.suspended?} class="ml-1 text-xs font-semibold text-error">
            · suspendido
          </span>
        </:col>
        <:col :let={user} field="email" label="Correo" sort search class="text-base-content/70">
          {to_string(user.email)}
        </:col>
        <:col :let={user} label="Rol">
          <% {role, _scope} = H.role_and_scope(profile_of(user), memberships_of(user)) %>
          <.admin_pill kind={(role == "Sin rol" && :plain) || :tag}>{role}</.admin_pill>
        </:col>
        <:col :let={user} label="Alcance" class="text-base-content/70">
          <% {_role, scope} = H.role_and_scope(profile_of(user), memberships_of(user)) %>
          {scope}
        </:col>
        <:col :let={user} label="Persona vinculada">
          <.admin_pill :if={linked_label(user)} kind={:plain}>{linked_label(user)}</.admin_pill>
          <.admin_pill :if={!linked_label(user)} kind={:alert}>Sin ficha de persona</.admin_pill>
        </:col>
        <:col
          :let={user}
          field="last_signed_in_at"
          label="Último acceso"
          sort
          filter={[type: :date_range]}
        >
          <% {kind, label} = last_access_label(user.last_signed_in_at) %>
          <.admin_pill kind={kind}>{label}</.admin_pill>
        </:col>
        <:filter
          field="suspended?"
          type="boolean"
          label="Acceso"
          labels={%{true: "Suspendido", false: "Activo"}}
        />
        <:filter
          field="sin_ficha"
          type="checkbox"
          label="Solo sin ficha de persona"
          fn={&filter_no_profile/2}
        />
        <:empty :let={ctx}>
          <p class="py-8 text-center text-sm text-base-content/60">
            {if ctx.filtered?,
              do: "Nadie coincide con esta búsqueda.",
              else: "Todavía no hay usuarios."}
          </p>
        </:empty>
      </Cinder.collection>

      <p class="mt-3 text-xs text-base-content/50">
        Un usuario sin ficha vinculada puede administrar, pero no aparece en ninguna lista de
        asistencia ni recibe alertas sobre sí mismo. Es correcto para un administrador técnico que no
        congrega; es un error para un líder de grupo.
      </p>

      <.invite_modal
        :if={@invite_open?}
        email={@invite_email}
        person_q={@invite_person_q}
        link={@invite_link}
        results={invite_results(assigns, @linkable)}
        linkable_count={length(@linkable)}
      />
    </Layouts.admin>
    """
  end

  # --- invite modal ---------------------------------------------------

  attr :email, :string, required: true
  attr :person_q, :string, required: true
  attr :link, :any, required: true
  attr :results, :list, required: true
  attr :linkable_count, :integer, required: true

  defp invite_modal(assigns) do
    ~H"""
    <div
      class="fixed inset-0 z-50 flex items-start justify-center bg-black/50 p-6 sm:p-12"
      phx-window-keydown="close_invite"
      phx-key="escape"
    >
      <form
        id="invite-form"
        phx-change="invite_change"
        phx-submit="invite_submit"
        class="flex max-h-full w-full max-w-[620px] flex-col overflow-y-auto rounded-lg bg-base-100 shadow-xl"
      >
        <div class="p-6 pb-0">
          <h2 class="text-xl font-extrabold tracking-tight">Invitar usuario</h2>
          <p class="mt-2 text-sm text-base-content/70">
            Se crea la credencial y se le manda un enlace mágico por correo. Vincula su ficha de
            persona ahora: crear el usuario y la ficha por separado es como se generan los duplicados.
          </p>

          <label class="mt-4 flex flex-col gap-1.5">
            <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
              Correo
            </span>
            <input
              type="email"
              name="email"
              value={@email}
              autocomplete="off"
              phx-debounce="150"
              placeholder="persona@iglesia.mx"
              class="h-10 rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 text-sm"
            />
          </label>
        </div>

        <div class="mt-5 border-t border-base-200 p-6">
          <span class="text-[11px] font-semibold uppercase tracking-wide text-base-content/60">
            Ficha de persona
          </span>

          <div class="mt-2 flex flex-col gap-1.5">
            <button
              type="button"
              phx-click="invite_link_none"
              class={[
                "rounded-[7px] border px-3 py-2 text-left text-[13px]",
                (@link == :none && "border-primary bg-primary/5 font-semibold") || "border-base-300"
              ]}
            >
              Sin ficha · administrador técnico que no congrega
            </button>
            <button
              type="button"
              phx-click="invite_link_new"
              class={[
                "rounded-[7px] border px-3 py-2 text-left text-[13px]",
                (@link == :new && "border-primary bg-primary/5 font-semibold") || "border-base-300"
              ]}
            >
              Crear una ficha nueva
            </button>
          </div>

          <div :if={@link == :new} class="mt-2 grid grid-cols-2 gap-2">
            <input
              type="text"
              name="first_name"
              placeholder="Nombre(s)"
              class="h-9 rounded-[7px] border border-base-300 bg-base-100 px-2 text-[13px]"
            />
            <input
              type="text"
              name="last_name"
              placeholder="Apellido(s)"
              class="h-9 rounded-[7px] border border-base-300 bg-base-100 px-2 text-[13px]"
            />
          </div>

          <p class="mt-4 text-[13px] text-base-content/70">
            …o vincula una ficha que ya existe:
          </p>
          <input
            type="text"
            name="persona_q"
            value={@person_q}
            autocomplete="off"
            phx-debounce="150"
            placeholder="Buscar ficha por nombre"
            class="mt-1.5 w-full rounded-[7px] border border-[#bab6b6] bg-base-100 px-3 py-2 text-sm"
          />

          <div class="mt-2 max-h-[200px] overflow-y-auto rounded-[7px] border border-base-200">
            <p :if={@person_q == ""} class="px-3 py-4 text-xs text-base-content/60">
              Escribe para buscar entre las {@linkable_count} fichas sin usuario.
            </p>
            <p
              :if={@person_q != "" && @results == []}
              class="px-3 py-4 text-xs text-base-content/60"
            >
              Ninguna ficha sin usuario coincide. Usa «Crear una ficha nueva» si es alguien nuevo.
            </p>
            <button
              :for={r <- @results}
              type="button"
              phx-click="invite_link_existing"
              phx-value-id={r.id}
              class={[
                "flex w-full items-center gap-2 border-b border-base-200 px-3 py-2 text-left text-[13px] last:border-0 hover:bg-base-200",
                @link == {:existing, r.id} && "bg-primary/5 font-semibold"
              ]}
            >
              <span class={[
                "flex h-4 w-4 flex-none items-center justify-center rounded-full border text-[10px]",
                (@link == {:existing, r.id} && "border-primary bg-primary text-primary-content") ||
                  "border-base-content/40"
              ]}>
                {if @link == {:existing, r.id}, do: "✓"}
              </span>
              {r.name}
            </button>
          </div>
        </div>

        <div class="flex items-center gap-2.5 border-t border-base-200 p-6">
          <button
            type="submit"
            disabled={@email == "" || @link == :unset}
            class="btn btn-primary btn-sm"
          >
            Invitar
          </button>
          <button type="button" phx-click="close_invite" class="btn btn-outline btn-sm">
            Cancelar
          </button>
          <span :if={@link == :unset} class="text-xs text-base-content/50">
            Elige qué hacer con la ficha para continuar.
          </span>
        </div>
      </form>
    </div>
    """
  end
end
