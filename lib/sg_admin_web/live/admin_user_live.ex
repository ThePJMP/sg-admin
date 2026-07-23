defmodule SgAdminWeb.AdminUserLive do
  @moduledoc """
  Admin-only detail view for a single user (`Profile`): edit name/phone/admin
  flag, and assign/remove leadership over `Network`/`Zone`/`Activity`. Reached
  by clicking a row in `AdminUsersLive`.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Accounts
  alias SgAdmin.Groups

  def mount(%{"id" => id}, _session, socket) do
    {:ok,
     socket
     |> assign(editing: false)
     |> assign_catalog()
     |> assign_profile(id)}
  end

  def handle_event("edit", _params, socket) do
    {:noreply, assign(socket, editing: true)}
  end

  def handle_event("cancel_edit", _params, socket) do
    {:noreply, assign(socket, editing: false)}
  end

  def handle_event("save", params, socket) do
    actor = socket.assigns.current_user

    Accounts.update_profile!(
      socket.assigns.profile,
      %{name: params["name"], phone: params["phone"], admin: Map.has_key?(params, "admin")},
      actor: actor
    )

    {:noreply,
     socket
     |> put_flash(:info, "Usuario actualizado")
     |> assign(editing: false)
     |> assign_profile(socket.assigns.profile.id)}
  end

  def handle_event("toggle_leader", %{"scope" => scope, "id" => id}, socket) do
    actor = socket.assigns.current_user
    profile_id = socket.assigns.profile.id

    case scope do
      "network" -> toggle_network_leader(profile_id, id, actor)
      "zone" -> toggle_zone_leader(profile_id, id, actor)
      "group" -> toggle_group_leader(profile_id, id, actor)
    end

    {:noreply, assign_profile(socket, profile_id)}
  end

  defp toggle_network_leader(profile_id, network_id, actor) do
    case Ash.get(Groups.NetworkLeader, %{profile_id: profile_id, network_id: network_id}, actor: actor) do
      {:ok, leader} ->
        Ash.destroy!(leader, actor: actor)

      _ ->
        Groups.create_network_leader!(%{profile_id: profile_id, network_id: network_id}, actor: actor)
    end
  end

  defp toggle_zone_leader(profile_id, zone_id, actor) do
    case Ash.get(Groups.ZoneLeader, %{profile_id: profile_id, zone_id: zone_id}, actor: actor) do
      {:ok, leader} ->
        Ash.destroy!(leader, actor: actor)

      _ ->
        Groups.create_zone_leader!(%{profile_id: profile_id, zone_id: zone_id}, actor: actor)
    end
  end

  defp toggle_group_leader(profile_id, activity_id, actor) do
    case Ash.get(Groups.Membership, %{profile_id: profile_id, activity_id: activity_id}, actor: actor) do
      {:ok, %{role: :leader} = membership} ->
        Ash.destroy!(membership, actor: actor)

      {:ok, membership} ->
        Groups.update_membership!(membership, %{role: :leader}, actor: actor)

      _ ->
        Groups.create_membership!(%{profile_id: profile_id, activity_id: activity_id, role: :leader},
          actor: actor
        )
    end
  end

  defp assign_catalog(socket) do
    actor = socket.assigns.current_user

    networks = Groups.list_networks!(actor: actor)
    zones = Groups.list_zones!(actor: actor)
    groups = Groups.list_activities!(actor: actor)

    assign(socket, networks: networks, zones: zones, groups: groups)
  end

  defp assign_profile(socket, id) do
    actor = socket.assigns.current_user

    profile =
      Accounts.get_profile!(id, actor: actor)
      |> Ash.load!(:user, authorize?: false)

    network_leader_ids = leader_ids(Groups.list_network_leaders!(actor: actor, query: [filter: [profile_id: id]]), :network_id)
    zone_leader_ids = leader_ids(Groups.list_zone_leaders!(actor: actor, query: [filter: [profile_id: id]]), :zone_id)
    group_leader_ids =
      leader_ids(
        Groups.list_activity_memberships!(actor: actor, query: [filter: [profile_id: id, role: :leader]]),
        :activity_id
      )

    assign(socket,
      profile: profile,
      page_title: profile.name,
      network_leader_ids: network_leader_ids,
      zone_leader_ids: zone_leader_ids,
      group_leader_ids: group_leader_ids
    )
  end

  defp leader_ids(leaders, fk), do: MapSet.new(leaders, &Map.fetch!(&1, fk))

  defp leads?(leader_ids, entity_id), do: MapSet.member?(leader_ids, entity_id)

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title={@profile.name}>
      <.link navigate={~p"/admin/users"} class="link text-sm">
        &larr; Volver a usuarios
      </.link>

      <div class="mt-4 max-w-md">
        <div :if={!@editing} class="flex items-center justify-between">
          <div>
            <span class="text-sm opacity-70">{@profile.user.email}</span>
            <span :if={@profile.admin} class="badge badge-sm ml-2">admin</span>
            <p :if={@profile.phone} class="text-sm opacity-70 mt-1">{@profile.phone}</p>
          </div>
          <button phx-click="edit" class="link text-sm">Editar</button>
        </div>

        <form :if={@editing} phx-submit="save" class="space-y-2">
          <input type="text" name="name" value={@profile.name} class="input w-full" placeholder="Nombre" />
          <input type="text" name="phone" value={@profile.phone} class="input w-full" placeholder="Teléfono" />
          <label class="flex items-center gap-2 text-sm">
            <input type="checkbox" name="admin" checked={@profile.admin} class="checkbox" />
            Administrador
          </label>
          <div class="flex gap-2">
            <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
            <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">Cancelar</button>
          </div>
        </form>
      </div>

      <div class="mt-8 grid grid-cols-1 sm:grid-cols-3 gap-6 text-sm max-w-3xl">
        <div>
          <p class="opacity-70 mb-2 font-medium">Redes</p>
          <label :for={network <- @networks} class="flex items-center gap-2 py-1">
            <input
              type="checkbox"
              checked={leads?(@network_leader_ids, network.id)}
              phx-click="toggle_leader"
              phx-value-scope="network"
              phx-value-id={network.id}
              class="checkbox checkbox-sm"
            />
            {network.name}
          </label>
        </div>
        <div>
          <p class="opacity-70 mb-2 font-medium">Zonas</p>
          <label :for={zone <- @zones} class="flex items-center gap-2 py-1">
            <input
              type="checkbox"
              checked={leads?(@zone_leader_ids, zone.id)}
              phx-click="toggle_leader"
              phx-value-scope="zone"
              phx-value-id={zone.id}
              class="checkbox checkbox-sm"
            />
            {zone.name}
          </label>
        </div>
        <div>
          <p class="opacity-70 mb-2 font-medium">Grupos</p>
          <label :for={group <- @groups} class="flex items-center gap-2 py-1">
            <input
              type="checkbox"
              checked={leads?(@group_leader_ids, group.id)}
              phx-click="toggle_leader"
              phx-value-scope="group"
              phx-value-id={group.id}
              class="checkbox checkbox-sm"
            />
            {group.name}
          </label>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end
end
