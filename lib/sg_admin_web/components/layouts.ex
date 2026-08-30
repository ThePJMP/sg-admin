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
    <header class="navbar px-4 sm:px-6 lg:px-8">
      <div class="flex-1">
        <a href="/" class="flex-1 flex w-fit items-center gap-2">
          <img src={~p"/images/logo.svg"} width="36" />
          <span class="text-sm font-semibold">v{Application.spec(:phoenix, :vsn)}</span>
        </a>
      </div>
      <div class="flex-none">
        <ul class="flex flex-column px-1 space-x-4 items-center">
          <li>
            <a href="https://phoenixframework.org/" class="btn btn-ghost">Website</a>
          </li>
          <li>
            <a href="https://github.com/phoenixframework/phoenix" class="btn btn-ghost">GitHub</a>
          </li>
          <li>
            <.theme_toggle />
          </li>
          <li>
            <a href="https://phoenix.hexdocs.pm/overview.html" class="btn btn-primary">
              Get Started <span aria-hidden="true">&rarr;</span>
            </a>
          </li>
        </ul>
      </div>
    </header>

    <main class="px-4 py-20 sm:px-6 lg:px-8">
      <div class="mx-auto max-w-2xl space-y-4">
        {render_slot(@inner_block)}
      </div>
    </main>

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
  attr :person_preview, :map, default: %{status: :closed, profile: nil}

  slot :inner_block, required: true

  def dashboard(assigns) do
    ~H"""
    <div class="drawer lg:drawer-open">
      <input id="sidebar-drawer" type="checkbox" class="drawer-toggle" />

      <div class="drawer-content flex flex-col">
        <nav class="navbar w-full bg-base-100">
          <label for="sidebar-drawer" aria-label="Abrir menú" class="btn btn-square btn-ghost drawer-button">
            <.icon name="hero-bars-3" class="my-1.5 inline-block size-4" />
          </label>

          <div class="flex-1 px-4">SG Admin</div>

          <div class="flex-none flex items-center gap-2">
            <.theme_toggle />

            <div class="dropdown dropdown-end">
              <div tabindex="0" role="button" class="btn btn-ghost gap-2">
                <.icon name="hero-user-circle" class="size-5" />
                <span class="hidden sm:inline text-sm">{@current_profile.name}</span>
              </div>
              <ul tabindex="0" class="dropdown-content menu bg-base-100 rounded-box z-10 mt-3 w-52 p-2 shadow border border-base-300">
                <li>
                  <.link navigate={~p"/profiles/#{@current_profile.id}"}>Mi perfil</.link>
                </li>
                <li>
                  <.link href={~p"/sign-out"} method="delete">Cerrar sesión</.link>
                </li>
              </ul>
            </div>
          </div>
        </nav>

        <main class="flex-1 overflow-y-auto md:pt-4 pt-4 px-6  bg-base-200">
          <div class="card">
            <h1 :if={@page_title} class="text-xl font-semibold">{@page_title}</h1>
            {render_slot(@inner_block)}
          </div>
        </main>

        <.flash_group flash={@flash} />
      </div>

      <div class="drawer-side is-drawer-close:overflow-visible">
        <label for="sidebar-drawer" aria-label="Cerrar menú" class="drawer-overlay"></label>

        <div class="flex min-h-full flex-col items-start bg-base-100 is-drawer-close:w-14 is-drawer-open:w-64">
          <ul class="menu w-full grow">
            <li>
              <.link navigate={~p"/"} class="is-drawer-close:tooltip is-drawer-close:tooltip-right" data-tip="Inicio">
                <.icon name="hero-home" class="my-1.5 inline-block size-4" />
                <span class="is-drawer-close:hidden">Inicio</span>
              </.link>
            </li>

            <li :if={@current_profile.admin} class="menu-title is-drawer-close:hidden">Administración</li>

            <li :if={@current_profile.admin}>
              <.link
                navigate={~p"/admin/users"}
                class="is-drawer-close:tooltip is-drawer-close:tooltip-right"
                data-tip="Usuarios"
              >
                <.icon name="hero-users" class="my-1.5 inline-block size-4" />
                <span class="is-drawer-close:hidden">Usuarios</span>
              </.link>
            </li>
            <li :if={@current_profile.admin}>
              <.link
                navigate={~p"/admin/catalog"}
                class="is-drawer-close:tooltip is-drawer-close:tooltip-right"
                data-tip="Catálogo"
              >
                <.icon name="hero-rectangle-stack" class="my-1.5 inline-block size-4" />
                <span class="is-drawer-close:hidden">Catálogo</span>
              </.link>
            </li>
            <li :if={@current_profile.admin}>
              <.link
                navigate={~p"/admin/person-preview-settings"}
                class="is-drawer-close:tooltip is-drawer-close:tooltip-right"
                data-tip="Vista previa"
              >
                <.icon name="hero-identification" class="my-1.5 inline-block size-4" />
                <span class="is-drawer-close:hidden">Vista previa</span>
              </.link>
            </li>
          </ul>
        </div>
      </div>
    </div>

    <.person_preview_panel person_preview={@person_preview} />
    """
  end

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
  def theme_toggle(assigns) do
    ~H"""
    <div class="card relative flex flex-row items-center border-2 border-base-300 bg-base-300 rounded-full">
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme=light]_&]:left-1/3 [[data-theme=dark]_&]:left-2/3 [[data-theme-source=system]_&]:!left-0 transition-[left]" />

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end
end
