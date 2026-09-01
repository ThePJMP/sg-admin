defmodule SgAdminWeb.AdminTitlesLive do
  @moduledoc """
  Admin-only per-`Organization` management of `Title`s (transversal church
  offices like "Anciano", independent of `Membership.role`). Reached from
  `AdminCatalogLive`'s Organization view via a "Cargos" link, mirrors
  `AdminGroupTypesLive`. Clicking a title navigates to `AdminTitleLive` to
  grant/revoke it to profiles.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Groups

  def mount(%{"organization_id" => organization_id}, _session, socket) do
    {:ok,
     socket
     |> assign(organization_id: organization_id)
     |> assign_organization()
     |> assign_titles()}
  end

  def handle_event("create_title", %{"name" => name}, socket) when name != "" do
    actor = socket.assigns.current_user

    Groups.create_title!(
      %{name: name, organization_id: socket.assigns.organization_id},
      actor: actor
    )

    {:noreply,
     socket
     |> put_flash(:info, "Cargo creado")
     |> assign_titles()}
  end

  def handle_event("create_title", _params, socket), do: {:noreply, socket}

  def handle_event("destroy_title", %{"id" => id}, socket) do
    actor = socket.assigns.current_user

    Groups.destroy_title!(Groups.get_title!(id, actor: actor), actor: actor)

    {:noreply,
     socket
     |> put_flash(:info, "Cargo eliminado")
     |> assign_titles()}
  end

  defp assign_organization(socket) do
    actor = socket.assigns.current_user
    org = Groups.get_organization!(socket.assigns.organization_id, actor: actor)
    assign(socket, organization: org, page_title: "Cargos · #{org.name}")
  end

  defp assign_titles(socket) do
    actor = socket.assigns.current_user
    org_id = socket.assigns.organization_id

    titles =
      Groups.Title
      |> Ash.Query.filter(organization_id == ^org_id)
      |> Ash.read!(actor: actor)
      |> Enum.sort_by(& &1.name)

    assign(socket, titles: titles)
  end

  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      page_title={@page_title}
      badges={@admin_health.badges}
    >
      <div class="space-y-6">
        <.link
          navigate={~p"/admin/catalog/organization/#{@organization.id}"}
          class="link text-sm"
        >
          &larr; Volver a {@organization.name}
        </.link>

        <div class="card bg-base-100 shadow-sm border border-base-300">
          <div class="card-body">
            <h2 class="card-title text-lg mb-2">Cargos</h2>
            <p class="text-sm opacity-70 mb-4">
              Cargos transversales de la iglesia (ej. "Anciano"), independientes del rol
              dentro de un grupo.
            </p>

            <form phx-submit="create_title" class="flex gap-2 items-center mb-4">
              <input type="text" name="name" placeholder="Nombre del cargo" class="input flex-1" />
              <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
            </form>

            <p :if={@titles == []} class="opacity-60 text-sm">
              Sin cargos todavía
            </p>

            <ul :if={@titles != []} class="divide-y divide-base-200">
              <li :for={title <- @titles} class="py-2 flex items-center justify-between gap-4">
                <.link
                  navigate={~p"/admin/titles/#{title.id}"}
                  class="link link-hover font-medium"
                >
                  {title.name}
                </.link>
                <button
                  phx-click="destroy_title"
                  phx-value-id={title.id}
                  data-confirm={"¿Eliminar el cargo \"#{title.name}\"?"}
                  class="btn btn-ghost btn-xs text-error"
                >
                  Eliminar
                </button>
              </li>
            </ul>
          </div>
        </div>
      </div>
    </Layouts.admin>
    """
  end
end
