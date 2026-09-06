defmodule SgAdminWeb.AdminUsersLive do
  @moduledoc """
  Tabla de Usuarios y roles (`/admin/users`) — `design_handoff_admin` §3 · §4,
  PLAN.md Etapa 6. Un usuario es una credencial de acceso que se cuelga de
  una ficha de persona: el líder que registra asistencia también es alguien
  a quien se le registra.

  La tabla la maneja el `User`, no el `Profile`, para poder mostrar el caso
  señalado del §4: un `User` **sin** ficha vinculada — puede administrar,
  pero no aparece en ninguna lista de asistencia ni recibe alertas sobre sí
  mismo (`Sin ficha de persona`, pastilla de alerta).

  **Invitar usuario** abre un modal que ofrece *primero* vincular una ficha
  existente antes de crear una nueva: crear `User` y `Profile` por separado
  es la vía por la que se generan la mitad de los duplicados (§4). El alta
  llama a `SgAdmin.Accounts.invite_user/3`, que además envía el enlace mágico.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Accounts
  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, Membership}
  alias SgAdminWeb.Helpers.EsDate

  @leader_roles [:leader, :sub_leader, :coordinator]

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Usuarios y roles", invite_open?: false)
     |> reset_invite()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    {:noreply, socket |> assign(query: params["q"] || "") |> load()}
  end

  defp load(socket) do
    actor = socket.assigns.current_user

    users =
      User
      |> Ash.Query.load(:profile)
      |> Ash.read!(actor: actor)

    ctx = context(actor)

    rows =
      users
      |> Enum.map(&row(&1, ctx))
      |> Enum.filter(&matches?(&1, socket.assigns.query))
      |> Enum.sort_by(&{(&1.linked? && 0) || 1, &1.name})

    assign(socket,
      rows: rows,
      total: length(users),
      linkable: linkable_profiles(actor)
    )
  end

  # --- derived data -------------------------------------------------

  defp context(actor) do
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
      |> Enum.group_by(& &1.profile_id, &Map.get(group_by_id, &1.group_id))

    %{group_by_profile: group_by_profile, leads_by_profile: leads_by_profile}
  end

  defp row(user, ctx) do
    profile = if is_struct(user.profile, Ash.NotLoaded), do: nil, else: user.profile
    group = profile && Map.get(ctx.group_by_profile, profile.id)
    {role, scope} = role_and_scope(profile, ctx)

    %{
      id: user.id,
      email: to_string(user.email),
      name: (profile && profile.name) || to_string(user.email),
      linked?: !!profile,
      suspended?: user.suspended?,
      role: role,
      scope: scope,
      linked_label: profile && linked_label(profile, group),
      last_signed_in_at: user.last_signed_in_at
    }
  end

  defp role_and_scope(nil, _ctx), do: {"Sin rol", "—"}
  defp role_and_scope(%{admin: true}, _ctx), do: {"Administrador", "Toda la iglesia"}

  defp role_and_scope(profile, ctx) do
    case Map.get(ctx.leads_by_profile, profile.id, []) do
      [] ->
        {"Sin rol", "—"}

      led ->
        role = if Enum.any?(led, &container_group?/1), do: "Líder de red", else: "Líder de grupo"
        {role, led |> Enum.map(& &1.name) |> scope_label()}
    end
  end

  defp scope_label([one]), do: one
  defp scope_label([a, b]), do: "#{a} y #{b}"
  defp scope_label([a | rest]), do: "#{a} y #{length(rest)} más"

  defp container_group?(nil), do: false

  defp container_group?(group) do
    settings = group.group_type && group.group_type.settings
    (settings && settings.shows_nested_members?) || false
  end

  defp linked_label(profile, nil), do: "#{profile.name} · Sin grupo"
  defp linked_label(profile, group), do: "#{profile.name} · #{group.name}"

  defp linkable_profiles(actor) do
    Profile
    |> Ash.Query.filter(is_nil(user_id))
    |> Ash.read!(actor: actor)
    |> Enum.map(&%{id: &1.id, name: &1.name, norm: norm(&1.name)})
    |> Enum.sort_by(& &1.name)
  end

  defp matches?(_row, ""), do: true

  defp matches?(row, q) do
    haystack = String.downcase("#{row.name} #{row.email}")
    String.contains?(haystack, String.downcase(q))
  end

  defp norm(string) do
    string
    |> String.normalize(:nfd)
    |> String.replace(~r/[\x{0300}-\x{036f}]/u, "")
    |> String.downcase()
  end

  # --- events ------------------------------------------------------

  @impl true
  def handle_event("search", %{"q" => q}, socket) do
    {:noreply, push_patch(socket, to: users_path(q))}
  end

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
         |> load()}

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

  defp users_path(""), do: ~p"/admin/users"
  defp users_path(q), do: ~p"/admin/users?#{[q: q]}"

  # --- rendering helpers ------------------------------------------

  defp invite_results(%{invite_person_q: q} = _assigns, _linkable) when q == "", do: []

  defp invite_results(assigns, linkable) do
    q = norm(String.trim(assigns.invite_person_q))
    Enum.filter(linkable, &String.contains?(&1.norm, q))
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

      <.admin_toolbar
        query={@query}
        filter="activos"
        show_filter={false}
        placeholder="Buscar usuario o correo"
        count={length(@rows)}
        total={@total}
      />

      <div class="mt-4 overflow-x-auto rounded-lg border border-base-300 bg-base-100">
        <table class="w-full min-w-[860px] text-[13px]">
          <thead>
            <tr class="text-[11px] font-semibold text-base-content/60 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-3 [&>th]:py-2.5 [&>th:first-child]:pl-4">
              <th class="text-left">Usuario</th>
              <th class="text-left">Correo</th>
              <th class="text-left">Rol</th>
              <th class="text-left">Alcance</th>
              <th class="text-left">Persona vinculada</th>
              <th class="text-left">Último acceso</th>
            </tr>
          </thead>
          <tbody>
            <tr
              :for={row <- @rows}
              class="[&>td]:border-b [&>td]:border-base-200 [&>td]:px-3 [&>td]:py-2.5 [&>td:first-child]:pl-4 last:[&>td]:border-0"
            >
              <td class="font-semibold">
                {row.name}
                <span :if={row.suspended?} class="ml-1 text-xs font-semibold text-error">
                  · suspendido
                </span>
              </td>
              <td class="text-base-content/70">{row.email}</td>
              <td>
                <.admin_pill kind={(row.role == "Sin rol" && :plain) || :tag}>{row.role}</.admin_pill>
              </td>
              <td class="text-base-content/70">{row.scope}</td>
              <td>
                <.admin_pill :if={row.linked?} kind={:plain}>{row.linked_label}</.admin_pill>
                <.admin_pill :if={!row.linked?} kind={:alert}>Sin ficha de persona</.admin_pill>
              </td>
              <td>
                <% {kind, label} = last_access_label(row.last_signed_in_at) %>
                <.admin_pill kind={kind}>{label}</.admin_pill>
              </td>
            </tr>
            <tr :if={@rows == []}>
              <td colspan="6" class="px-4 py-8 text-center text-sm text-base-content/60">
                Nadie coincide con esta búsqueda.
              </td>
            </tr>
          </tbody>
        </table>
      </div>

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
