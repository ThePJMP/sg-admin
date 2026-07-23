defmodule SgAdminWeb.AdminCatalogLive do
  @moduledoc """
  Admin-only CRUD for the `Network` > `Zone` > `Group` catalog itself
  (PLAN.md step 10) — leader/encargado assignment already lives in
  `AdminUsersLive`. Each level offers add/edit/delete, scoped to its parent.

  Uses plain HTML forms with direct Ash calls (no `AshPhoenix.Form`): the
  catalog fields are just a required `name`, so there's no validation
  complex enough to need form state, same reasoning as the leader toggles
  in `AdminUsersLive`.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Catálogo", editing: nil)
     |> assign_catalog()}
  end

  def handle_event("edit", %{"scope" => scope, "id" => id}, socket) do
    {:noreply, assign(socket, editing: {scope, id})}
  end

  def handle_event("cancel_edit", _params, socket) do
    {:noreply, assign(socket, editing: nil)}
  end

  def handle_event("delete", %{"scope" => scope, "id" => id}, socket) do
    actor = socket.assigns.current_user

    case scope do
      "organization" -> Groups.destroy_organization!(Groups.get_organization!(id, actor: actor), actor: actor)
      "network" -> Groups.destroy_network!(Groups.get_network!(id, actor: actor), actor: actor)
      "zone" -> Groups.destroy_zone!(Groups.get_zone!(id, actor: actor), actor: actor)
      "group" -> Groups.destroy_activity!(Groups.get_activity!(id, actor: actor), actor: actor)
    end

    {:noreply, socket |> put_flash(:info, "Eliminado") |> assign_catalog()}
  end

  def handle_event("save_edit", %{"scope" => scope, "record_id" => id, "name" => name}, socket) do
    actor = socket.assigns.current_user

    case scope do
      "organization" ->
        Groups.update_organization!(Groups.get_organization!(id, actor: actor), %{name: name}, actor: actor)

      "network" ->
        Groups.update_network!(Groups.get_network!(id, actor: actor), %{name: name}, actor: actor)

      "zone" ->
        Groups.update_zone!(Groups.get_zone!(id, actor: actor), %{name: name}, actor: actor)

      "group" ->
        Groups.update_activity!(Groups.get_activity!(id, actor: actor), %{name: name}, actor: actor)
    end

    {:noreply,
     socket
     |> put_flash(:info, "Actualizado")
     |> assign(editing: nil)
     |> assign_catalog()}
  end

  def handle_event("create_organization", %{"name" => name}, socket) when name != "" do
    actor = socket.assigns.current_user
    Groups.create_organization!(%{name: name}, actor: actor)

    {:noreply, socket |> put_flash(:info, "Organización creada") |> assign_catalog()}
  end

  def handle_event("create_organization", _params, socket), do: {:noreply, socket}

  def handle_event("create_network", %{"name" => name, "organization_id" => org_id}, socket)
      when name != "" and org_id != "" do
    actor = socket.assigns.current_user
    Groups.create_network!(%{name: name, organization_id: org_id}, actor: actor)

    {:noreply, socket |> put_flash(:info, "Red creada") |> assign_catalog()}
  end

  def handle_event("create_network", _params, socket), do: {:noreply, socket}

  def handle_event("create_zone", %{"network_id" => network_id, "name" => name}, socket)
      when name != "" do
    actor = socket.assigns.current_user
    Groups.create_zone!(network_id, %{name: name}, actor: actor)

    {:noreply, socket |> put_flash(:info, "Zona creada") |> assign_catalog()}
  end

  def handle_event("create_zone", _params, socket), do: {:noreply, socket}

  def handle_event("create_group", %{"zone_id" => zone_id, "name" => name}, socket)
      when name != "" do
    actor = socket.assigns.current_user
    Groups.create_activity!(zone_id, %{name: name}, actor: actor)

    {:noreply, socket |> put_flash(:info, "Grupo creado") |> assign_catalog()}
  end

  def handle_event("create_group", _params, socket), do: {:noreply, socket}

  defp assign_catalog(socket) do
    actor = socket.assigns.current_user

    organizations = Groups.list_organizations!(actor: actor) |> Enum.sort_by(& &1.name)
    networks = Groups.list_networks!(actor: actor) |> Enum.sort_by(& &1.name)
    zones = Groups.list_zones!(actor: actor) |> Enum.sort_by(& &1.name)
    groups = Groups.list_activities!(actor: actor) |> Enum.sort_by(& &1.name)

    assign(socket, organizations: organizations, networks: networks, zones: zones, groups: groups)
  end

  defp editing?(editing, scope, id), do: editing == {scope, id}

  defp name_of(records, id) do
    case Enum.find(records, &(&1.id == id)) do
      %{name: name} -> name
      nil -> "?"
    end
  end

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title="Catálogo">
      <div class="space-y-10">
      <section>
        <h2 class="text-lg font-semibold mb-2">Organizaciones</h2>
        <ul class="divide-y">
          <li :for={org <- @organizations} class="py-2">
            <div :if={!editing?(@editing, "organization", org.id)} class="flex items-center justify-between">
              <span>{org.name}</span>
              <div class="flex gap-2">
                <button phx-click="edit" phx-value-scope="organization" phx-value-id={org.id} class="link text-sm">
                  Editar
                </button>
                <button
                  phx-click="delete"
                  phx-value-scope="organization"
                  phx-value-id={org.id}
                  data-confirm="¿Eliminar esta organización?"
                  class="link text-sm"
                >
                  Eliminar
                </button>
              </div>
            </div>

            <form
              :if={editing?(@editing, "organization", org.id)}
              phx-submit="save_edit"
              class="flex gap-2 items-center"
            >
              <input type="hidden" name="scope" value="organization" />
              <input type="hidden" name="record_id" value={org.id} />
              <input type="text" name="name" value={org.name} class="input" />
              <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
              <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">Cancelar</button>
            </form>
          </li>
        </ul>

        <form phx-submit="create_organization" class="flex gap-2 items-center mt-3">
          <input type="text" name="name" placeholder="Nueva organización" class="input" />
          <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
        </form>
      </section>

      <section>
        <h2 class="text-lg font-semibold mb-2">Redes</h2>
        <ul class="divide-y">
          <li :for={network <- @networks} class="py-2">
            <div :if={!editing?(@editing, "network", network.id)} class="flex items-center justify-between">
              <span>{network.name}</span>
              <div class="flex gap-2">
                <button phx-click="edit" phx-value-scope="network" phx-value-id={network.id} class="link text-sm">
                  Editar
                </button>
                <button
                  phx-click="delete"
                  phx-value-scope="network"
                  phx-value-id={network.id}
                  data-confirm="¿Eliminar esta red?"
                  class="link text-sm"
                >
                  Eliminar
                </button>
              </div>
            </div>

            <form
              :if={editing?(@editing, "network", network.id)}
              phx-submit="save_edit"
              class="flex gap-2 items-center"
            >
              <input type="hidden" name="scope" value="network" />
              <input type="hidden" name="record_id" value={network.id} />
              <input type="text" name="name" value={network.name} class="input" />
              <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
              <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">Cancelar</button>
            </form>
          </li>
        </ul>

        <form :for={org <- @organizations} phx-submit="create_network" class="flex gap-2 items-center mt-3">
          <input type="hidden" name="organization_id" value={org.id} />
          <input type="text" name="name" placeholder={"Nueva red en #{org.name}"} class="input" />
          <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
        </form>
      </section>

      <section>
        <h2 class="text-lg font-semibold mb-2">Zonas</h2>
        <ul class="divide-y">
          <li :for={zone <- @zones} class="py-2">
            <div :if={!editing?(@editing, "zone", zone.id)} class="flex items-center justify-between">
              <span>{zone.name} <span class="opacity-60 text-sm">({name_of(@networks, zone.network_id)})</span></span>
              <div class="flex gap-2">
                <button phx-click="edit" phx-value-scope="zone" phx-value-id={zone.id} class="link text-sm">
                  Editar
                </button>
                <button
                  phx-click="delete"
                  phx-value-scope="zone"
                  phx-value-id={zone.id}
                  data-confirm="¿Eliminar esta zona?"
                  class="link text-sm"
                >
                  Eliminar
                </button>
              </div>
            </div>

            <form
              :if={editing?(@editing, "zone", zone.id)}
              phx-submit="save_edit"
              class="flex gap-2 items-center"
            >
              <input type="hidden" name="scope" value="zone" />
              <input type="hidden" name="record_id" value={zone.id} />
              <input type="text" name="name" value={zone.name} class="input" />
              <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
              <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">Cancelar</button>
            </form>
          </li>
        </ul>

        <form :for={network <- @networks} phx-submit="create_zone" class="flex gap-2 items-center mt-3">
          <input type="hidden" name="network_id" value={network.id} />
          <input type="text" name="name" placeholder={"Nueva zona en #{network.name}"} class="input" />
          <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
        </form>
      </section>

      <section>
        <h2 class="text-lg font-semibold mb-2">Grupos</h2>
        <ul class="divide-y">
          <li :for={group <- @groups} class="py-2">
            <div :if={!editing?(@editing, "group", group.id)} class="flex items-center justify-between">
              <span>{group.name} <span class="opacity-60 text-sm">({name_of(@zones, group.zone_id)})</span></span>
              <div class="flex gap-2">
                <button phx-click="edit" phx-value-scope="group" phx-value-id={group.id} class="link text-sm">
                  Editar
                </button>
                <button
                  phx-click="delete"
                  phx-value-scope="group"
                  phx-value-id={group.id}
                  data-confirm="¿Eliminar este grupo?"
                  class="link text-sm"
                >
                  Eliminar
                </button>
              </div>
            </div>

            <form
              :if={editing?(@editing, "group", group.id)}
              phx-submit="save_edit"
              class="flex gap-2 items-center"
            >
              <input type="hidden" name="scope" value="group" />
              <input type="hidden" name="record_id" value={group.id} />
              <input type="text" name="name" value={group.name} class="input" />
              <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
              <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">Cancelar</button>
            </form>
          </li>
        </ul>

        <form :for={zone <- @zones} phx-submit="create_group" class="flex gap-2 items-center mt-3">
          <input type="hidden" name="zone_id" value={zone.id} />
          <input type="text" name="name" placeholder={"Nuevo grupo en #{zone.name}"} class="input" />
          <button type="submit" class="btn btn-primary btn-sm">Agregar</button>
        </form>
      </section>
      </div>
    </Layouts.dashboard>
    """
  end
end
