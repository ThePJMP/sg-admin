defmodule SgAdminWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use SgAdminWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  # Same switch the router uses for `/dev/mailbox`: the shortcut below only
  # exists where that route does (dev), never in test or prod.
  @dev_routes? Application.compile_env(:sg_admin, :dev_routes, false) == true

  @doc """
  Whether to show the "open the mailbox" shortcut: dev only, and only on the
  sign-in / magic-link screens, where the magic-link email is what you wait for.
  """
  def show_dev_mailbox?(%{request_path: path}) when @dev_routes? do
    String.starts_with?(path, "/sign-in") or String.starts_with?(path, "/auth")
  end

  def show_dev_mailbox?(_conn), do: false

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  slot :inner_block, required: true

  def app(assigns) do
    ~H"""
    <div class="min-h-screen bg-base-200 text-base-content">
      <header class="navbar px-4 sm:px-6 lg:px-8">
        <div class="flex-1">
          <a href="/" class="flex w-fit items-center gap-2.5">
            <span class="flex size-[26px] items-center justify-center rounded-md bg-primary text-[12px] font-bold text-primary-content">
              SG
            </span>
            <span class="text-sm font-bold">SG Admin</span>
          </a>
        </div>
        <div class="flex-none">
          <.theme_toggle />
        </div>
      </header>

      <main class="px-4 py-20 sm:px-6 lg:px-8">
        <div class="mx-auto max-w-2xl space-y-4">
          {render_slot(@inner_block)}
        </div>
      </main>
    </div>

    <.flash_group flash={@flash} />
    """
  end

  @doc """
  Renders the authenticated admin dashboard shell: top navbar + left sidebar.

  ## Examples

      <Layouts.dashboard flash={@flash} current_profile={@current_profile}>
        <h1>Content</h1>
      </Layouts.dashboard>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :current_profile, :map, required: true, doc: "the current user's Profile"
  attr :page_title, :string, default: nil

  attr :can_take_attendance?, :boolean,
    default: true,
    doc:
      "whether to show \"Pasar lista\" in the nav. Assigned by SgAdminWeb.LiveUserAuth's :assign_can_take_attendance on_mount."

  attr :crumb, :string,
    default: nil,
    doc: "small context line above the screen title (§1 breadcrumb bar)"

  attr :back, :string,
    default: nil,
    doc:
      "path for the mobile contextual back link. Set on pushed screens (capture, profile, group detail); leave nil on the three tab roots."

  attr :active, :atom,
    default: nil,
    doc:
      "which nav item to mark active (:panel, :metrics, :attendance, :people, :consolidation, :alerts, :admin)"

  slot :inner_block, required: true

  slot :controls,
    doc: "right-aligned controls for the breadcrumb bar (event/period selectors, CTA)"

  def dashboard(assigns) do
    ~H"""
    <div class="drawer lg:drawer-open">
      <input id="sidebar-drawer" type="checkbox" class="drawer-toggle" />

      <div class="drawer-content flex min-h-screen flex-col bg-base-200">
        <div class="flex flex-wrap items-center gap-x-4 gap-y-3 border-b border-base-300 px-4 py-3 lg:px-[22px]">
          <div class="flex min-w-0 flex-1 basis-40 flex-col">
            <.link
              :if={@back}
              navigate={@back}
              class="mb-0.5 -ml-1 flex min-h-6 w-fit items-center gap-0.5 text-[13px] font-bold text-primary lg:hidden"
            >
              <.icon name="hero-chevron-left" class="size-4" /> Atrás
            </.link>
            <div :if={@crumb} class="truncate text-xs text-base-content/70">{@crumb}</div>
            <h1 :if={@page_title} class="truncate text-xl font-bold tracking-tight">
              {@page_title}
            </h1>
          </div>

          <div class="flex flex-none items-center gap-2 lg:hidden">
            <.mobile_menu current_profile={@current_profile} />
          </div>

          <div class="flex basis-full flex-wrap items-center gap-x-2.5 gap-y-2 lg:basis-auto">
            {render_slot(@controls)}
            <.theme_toggle class="hidden lg:flex" />
          </div>
        </div>

        <main class="flex-1 overflow-y-auto bg-base-200 px-4 py-[18px] pb-[76px] lg:px-[22px] lg:pb-[18px]">
          {render_slot(@inner_block)}
        </main>

        <.flash_group flash={@flash} />
      </div>

      <div class="drawer-side z-50">
        <label for="sidebar-drawer" class="drawer-overlay">
          <span class="sr-only">Cerrar menú</span>
        </label>

        <div class="flex min-h-full w-[228px] flex-col border-r border-base-300 bg-base-200">
          <div class="px-[18px] pb-4 pt-[18px]">
            <div class="flex items-center gap-2.5">
              <div class="flex size-[26px] items-center justify-center rounded-md bg-primary text-[12px] font-bold text-primary-content">
                SG
              </div>
              <div class="leading-tight">
                <div class="text-sm font-bold">SG Admin</div>
                <div class="text-[11px] text-base-content/70">Asistencia y seguimiento</div>
              </div>
            </div>
          </div>

          <nav class="flex flex-col gap-0.5 px-2.5">
            <.nav_item label="Hoy" href={~p"/"} active={@active in [:panel, :metrics]} />
            <.nav_item label="Alertas" href={~p"/alerts"} active={@active == :alerts}>
              <:extra>
                <.live_component
                  module={SgAdminWeb.AlertCountBadge}
                  id="alert-count-sidebar"
                  profile_id={@current_profile.id}
                />
              </:extra>
            </.nav_item>
            <.nav_item
              :if={@can_take_attendance?}
              label="Pasar lista"
              href={~p"/attendance"}
              active={@active == :attendance}
            />
            <.nav_item label="Gente" href={~p"/people"} active={@active == :people} />
            <.nav_item
              label="Casos"
              href={~p"/consolidation"}
              active={@active == :consolidation}
            />

            <%= if @current_profile.admin do %>
              <div class="mt-3 px-3 pb-1 text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
                Administración
              </div>
              <.nav_item
                label="Panel de administración"
                href={~p"/admin"}
                active={@active == :admin}
              />
            <% end %>
          </nav>

          <div class="mt-auto border-t border-base-300 px-3.5 py-3">
            <div class="text-[13px] font-semibold">{@current_profile.name}</div>
            <div class="mb-2 text-[11px] leading-snug text-base-content/70">
              {if @current_profile.admin, do: "Administrador", else: "Líder"}
            </div>
            <div class="flex gap-3 text-xs">
              <.link navigate={~p"/profiles/#{@current_profile.id}"} class="link link-hover">
                Mi perfil
              </.link>
              <.link href={~p"/sign-out"} method="delete" class="link link-hover">Salir</.link>
            </div>
          </div>
        </div>
      </div>
    </div>

    <nav
      aria-label="Navegación principal"
      class="fixed inset-x-0 bottom-0 z-40 flex border-t border-base-300 bg-base-100 pb-[env(safe-area-inset-bottom)] lg:hidden"
    >
      <.bottom_nav_item
        label="Hoy"
        href={~p"/"}
        icon="hero-home"
        active={@active in [:panel, :metrics]}
      />
      <.bottom_nav_item
        label="Alertas"
        href={~p"/alerts"}
        icon="hero-bell-alert"
        active={@active == :alerts}
      >
        <:extra>
          <.live_component
            module={SgAdminWeb.AlertCountBadge}
            id="alert-count-bottom"
            profile_id={@current_profile.id}
            class="absolute -right-2 -top-1.5"
          />
        </:extra>
      </.bottom_nav_item>
      <.bottom_nav_item
        :if={@can_take_attendance?}
        label="Pasar lista"
        href={~p"/attendance"}
        icon="hero-clipboard-document-check"
        active={@active == :attendance}
      />
      <.bottom_nav_item
        label="Gente"
        href={~p"/people"}
        icon="hero-users"
        active={@active in [:people, :consolidation]}
      />
    </nav>
    """
  end

  @doc """
  Mobile segment shared by the two halves of «Gente»: the people list and the
  cases board (`/consolidation`). Desktop reaches the board from the sidebar.
  """
  attr :active, :atom, required: true, values: [:people, :cases]

  def people_cases_segment(assigns) do
    ~H"""
    <div
      id="people-cases-segment"
      class="mb-4 flex gap-0.5 rounded-[7px] border border-base-300 bg-base-200 p-0.5 lg:hidden"
    >
      <.link
        :for={
          {key, label, href} <- [
            {:people, "Personas", ~p"/people"},
            {:cases, "Casos", ~p"/consolidation"}
          ]
        }
        navigate={href}
        aria-current={(@active == key && "page") || nil}
        class={[
          "flex-1 rounded-[5px] px-2.5 py-1.5 text-center text-[13px] transition-colors",
          (@active == key && "bg-base-100 font-semibold shadow-sm") ||
            "font-medium text-base-content/70"
        ]}
      >
        {label}
      </.link>
    </div>
    """
  end

  @doc """
  Renders the system-administration shell (`design_handoff_admin/README.md` §1,
  PLAN.md Etapa 1): the same chrome as `dashboard/1` — drawer sidebar,
  breadcrumb header — but with the four admin navigation groups and a header
  that also carries a subtitle and a primary action.

  ## Example

      <Layouts.admin flash={@flash} current_profile={@current_profile}
                     active={:health} page_title="Salud del sistema"
                     subtitle="Lo que impide que los números signifiquen algo.">
        <:primary_action><button class="btn btn-primary btn-sm">Nuevo evento</button></:primary_action>
        ...
      </Layouts.admin>
  """
  attr :flash, :map, required: true
  attr :current_profile, :map, required: true
  attr :page_title, :string, default: nil
  attr :subtitle, :string, default: nil
  attr :org_name, :string, default: nil

  attr :active, :atom,
    default: nil,
    doc:
      "nav item to mark active: :health :structure :people :users :alerts_config :absence_reasons :consolidation_stages :audit"

  attr :back, :string, default: nil, doc: "path for the return link shown above the title"

  attr :back_label, :string,
    default: nil,
    doc: "label for the return link (defaults to \"Volver\")"

  attr :badges, :map,
    default: %{},
    doc: "nav-item pending counts, e.g. %{health: 5, people: 1} — renders a red pill"

  slot :inner_block, required: true
  slot :primary_action, doc: "right-aligned primary action in the content header"

  def admin(assigns) do
    ~H"""
    <div class="drawer lg:drawer-open">
      <input id="sidebar-drawer" type="checkbox" class="drawer-toggle" />

      <div class="drawer-content flex min-h-screen flex-col bg-base-200">
        <div class="flex flex-wrap items-center gap-x-4 gap-y-3 border-b border-base-300 px-4 py-3 lg:px-[22px]">
          <label
            for="sidebar-drawer"
            aria-label="Abrir menú"
            class="btn btn-square btn-ghost btn-sm lg:hidden"
          >
            <.icon name="hero-bars-3" class="size-5" />
          </label>

          <div class="flex min-w-0 flex-1 basis-40 flex-col">
            <.link
              :if={@back}
              navigate={@back}
              class="mb-0.5 -ml-1 flex min-h-6 w-fit items-center gap-0.5 text-[13px] font-semibold text-primary"
            >
              <.icon name="hero-chevron-left" class="size-4" /> {@back_label || "Volver"}
            </.link>
            <h1 :if={@page_title} class="truncate text-xl font-bold tracking-tight">
              {@page_title}
            </h1>
            <p :if={@subtitle} class="mt-0.5 max-w-[68ch] text-[13px] text-base-content/70">
              {@subtitle}
            </p>
          </div>

          <div class="flex flex-wrap items-center gap-x-2.5 gap-y-2">
            {render_slot(@primary_action)}
            <.theme_toggle class="hidden lg:flex" />
          </div>
        </div>

        <main class="flex-1 overflow-y-auto bg-base-200 px-4 py-[18px] pb-[76px] lg:px-[22px] lg:pb-[18px]">
          {render_slot(@inner_block)}
        </main>

        <.flash_group flash={@flash} />
      </div>

      <div class="drawer-side z-50">
        <label for="sidebar-drawer" class="drawer-overlay">
          <span class="sr-only">Cerrar menú</span>
        </label>

        <div class="flex min-h-full w-[228px] flex-col border-r border-base-300 bg-base-200">
          <div class="px-[18px] pb-4 pt-[18px]">
            <div class="flex items-center gap-2.5">
              <div class="flex size-[26px] items-center justify-center rounded-md bg-primary text-[12px] font-bold text-primary-content">
                SG
              </div>
              <div class="leading-tight">
                <div class="text-sm font-bold">Administración</div>
                <div class="text-[11px] text-base-content/70">
                  {@org_name || "Sistema"}
                </div>
              </div>
            </div>
          </div>

          <nav class="flex flex-1 flex-col gap-0.5 overflow-y-auto px-2.5 pb-2">
            <.admin_nav_group
              :for={{group, items} <- admin_nav()}
              group={group}
              items={items}
              active={@active}
              badges={@badges}
            />
            <.link
              navigate={~p"/"}
              class="mt-3 rounded-[7px] px-3 py-2 text-[13px] font-medium text-base-content/70 hover:bg-base-100/60"
            >
              ← Volver al panel
            </.link>
          </nav>

          <div class="border-t border-base-300 px-3.5 py-3">
            <div class="text-[13px] font-semibold">{@current_profile.name}</div>
            <div class="mb-2 text-[11px] leading-snug text-base-content/70">
              {if @current_profile.admin, do: "Administrador del sistema", else: "Líder"}
            </div>
            <div class="flex gap-3 text-xs">
              <.link navigate={~p"/profiles/#{@current_profile.id}"} class="link link-hover">
                Mi perfil
              </.link>
              <.link href={~p"/sign-out"} method="delete" class="link link-hover">Salir</.link>
            </div>
          </div>
        </div>
      </div>
    </div>
    """
  end

  # Cada sección del panel de administración y su ruta.
  defp admin_nav do
    [
      {"Estructura",
       [
         {:events, "Eventos", ~p"/admin/events"},
         {:group_types, "Tipos de grupo", ~p"/admin/group-types"},
         {:groups, "Grupos y líderes", ~p"/admin/groups"},
         {:titles, "Cargos", ~p"/admin/titles"}
       ]},
      {"Personas",
       [
         {:people, "Personas", ~p"/admin/people"},
         {:users, "Usuarios y roles", ~p"/admin/users"}
       ]},
      {"Reglas",
       [
         {:alerts_config, "Configuración de alertas", ~p"/admin/alerts"},
         {:absence_reasons, "Motivos de ausencia", ~p"/admin/absence-reasons"},
         {:consolidation_stages, "Procesos de seguimiento", ~p"/admin/consolidation"}
       ]},
      {"Sistema",
       [
         {:health, "Salud del sistema", ~p"/admin"}
         | audit_nav_item()
       ]}
    ]
  end

  # `mostrarAuditoria` (design_handoff_admin §10).
  @audit_log_enabled Application.compile_env(:sg_admin, :admin_audit_log, true)

  defp audit_nav_item do
    if @audit_log_enabled do
      [{:audit, "Registro de auditoría", ~p"/admin/audit"}]
    else
      []
    end
  end

  attr :group, :string, required: true
  attr :items, :list, required: true
  attr :active, :atom, default: nil
  attr :badges, :map, default: %{}

  defp admin_nav_group(assigns) do
    ~H"""
    <div class="mt-4 flex flex-col gap-0.5 first:mt-1">
      <div class="px-3 pb-1 text-[11px] font-semibold uppercase tracking-wide text-base-content/70">
        {@group}
      </div>
      <.nav_item
        :for={{key, label, href} <- @items}
        label={label}
        href={href}
        active={@active == key}
        badge={Map.get(@badges, key)}
      />
    </div>
    """
  end

  attr :label, :string, required: true
  attr :href, :string, required: true
  attr :active, :boolean, default: false
  attr :badge, :any, default: nil, doc: "count shown as a red pill on the right"
  slot :extra, doc: "rendered after the label, e.g. an async count pill"

  defp nav_item(assigns) do
    ~H"""
    <.link
      navigate={@href}
      aria-current={@active && "page"}
      class={[
        "flex items-center justify-between gap-2 rounded-[7px] px-3 py-2 text-[13px] transition-colors",
        @active &&
          "bg-base-100 font-semibold text-base-content shadow-[0_1px_2px_rgba(32,30,29,.10)] ring-1 ring-inset ring-base-300",
        !@active && "font-medium text-base-content/70 hover:bg-base-100/60"
      ]}
    >
      <span class="truncate">{@label}</span>
      <span
        :if={@badge}
        class="flex-none rounded-full bg-primary px-1.5 py-0.5 text-[10px] font-bold leading-none text-primary-content"
      >
        {@badge}
      </span>
      {render_slot(@extra)}
    </.link>
    """
  end

  attr :label, :string, required: true
  attr :href, :string, required: true
  attr :icon, :string, required: true
  attr :active, :boolean, default: false
  slot :extra, doc: "badge pinned to the icon's corner"

  defp bottom_nav_item(assigns) do
    ~H"""
    <.link
      navigate={@href}
      aria-current={@active && "page"}
      class={[
        "flex flex-1 flex-col items-center gap-0.5 py-2 text-[11px] font-semibold",
        (@active && "text-primary") || "text-base-content/70"
      ]}
    >
      <span class="relative">
        <.icon name={@icon} class="size-5" />
        {render_slot(@extra)}
      </span>
      {@label}
    </.link>
    """
  end

  # The mobile identity/settings menu — replaces the slide-in drawer on
  # phones, where the three bottom-nav tabs are the real navigation. Plain
  # <details> so it works without a hook.
  attr :current_profile, :map, required: true

  defp mobile_menu(assigns) do
    ~H"""
    <details class="dropdown dropdown-end">
      <summary
        class="btn btn-circle btn-ghost btn-sm list-none [&::-webkit-details-marker]:hidden"
        aria-label="Cuenta y ajustes"
      >
        <span class="flex size-7 items-center justify-center rounded-full bg-primary text-[11px] font-bold text-primary-content">
          {initials(@current_profile.name)}
        </span>
      </summary>
      <ul class="menu dropdown-content z-50 mt-2 w-56 gap-0.5 rounded-box border border-base-300 bg-base-100 p-2 shadow-lg">
        <li class="menu-title px-2 pb-1 text-[13px] font-semibold text-base-content">
          {@current_profile.name}
          <span class="block text-[11px] font-normal text-base-content/70">
            {if @current_profile.admin, do: "Administrador", else: "Líder"}
          </span>
        </li>
        <li>
          <.link navigate={~p"/profiles/#{@current_profile.id}"}>Mi perfil</.link>
        </li>
        <%= if @current_profile.admin do %>
          <li><.link navigate={~p"/admin"}>Panel de administración</.link></li>
        <% end %>
        <li>
          <.link href={~p"/sign-out"} method="delete">Salir</.link>
        </li>
        <li class="mt-1 border-t border-base-200 pt-2">
          <div class="flex items-center justify-between p-0 hover:bg-transparent">
            <span class="text-[13px]">Tema</span>
            <.theme_toggle />
          </div>
        </li>
      </ul>
    </details>
    """
  end

  defp initials(name) when is_binary(name) do
    name
    |> String.split(~r/\s+/, trim: true)
    |> Enum.take(2)
    |> Enum.map_join(&String.slice(&1, 0, 1))
    |> String.upcase()
    |> case do
      "" -> "?"
      value -> value
    end
  end

  defp initials(_), do: "?"

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  attr :class, :string, default: nil

  def theme_toggle(assigns) do
    ~H"""
    <div class={[
      "card relative flex flex-row items-center border-2 border-base-300 bg-base-300 rounded-full",
      @class
    ]}>
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme=light]_&]:left-1/3 [[data-theme=dark]_&]:left-2/3 [[data-theme-source=system]_&]:!left-0 transition-[left]" />

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
        aria-label="Tema del sistema"
        title="Tema del sistema"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
        aria-label="Tema claro"
        title="Tema claro"
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
        aria-label="Tema oscuro"
        title="Tema oscuro"
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end
end
