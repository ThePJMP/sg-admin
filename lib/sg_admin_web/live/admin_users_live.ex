defmodule SgAdminWeb.AdminUsersLive do
  use SgAdminWeb, :live_view

  alias SgAdmin.Accounts
  alias SgAdmin.Groups

  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(page_title: "Usuarios", editing_id: nil)
     |> assign_catalog()
     |> assign_profiles()}
  end

  def handle_event("edit", %{"id" => id}, socket) do
    {:noreply, assign(socket, editing_id: id)}
  end

  def handle_event("cancel_edit", _params, socket) do
    {:noreply, assign(socket, editing_id: nil)}
  end

  def handle_event(
        "save",
        %{"profile_id" => id, "name" => name, "phone" => phone} = params,
        socket
      ) do
    actor = socket.assigns.current_user
    profile = Enum.find(socket.assigns.profiles, &(&1.id == id))

    Accounts.update_profile!(
      profile,
      %{name: name, phone: phone, admin: Map.has_key?(params, "admin")},
      actor: actor
    )

    {:noreply,
     socket
     |> put_flash(:info, "Usuario actualizado")
     |> assign(editing_id: nil)
     |> assign_profiles()}
  end

  def handle_event("toggle_leader", %{"scope" => scope, "profile_id" => profile_id, "id" => id}, socket) do
    actor = socket.assigns.current_user

    case scope do
      "network" -> toggle_network_leader(profile_id, id, actor)
      "zone" -> toggle_zone_leader(profile_id, id, actor)
      "group" -> toggle_group_leader(profile_id, id, actor)
    end

    {:noreply, assign_profiles(socket)}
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

  defp toggle_group_leader(profile_id, group_id, actor) do
    case Ash.get(Groups.GroupLeader, %{profile_id: profile_id, activity_id: group_id}, actor: actor) do
      {:ok, leader} ->
        Ash.destroy!(leader, actor: actor)

      _ ->
        Groups.create_activity_leader!(%{profile_id: profile_id, activity_id: group_id}, actor: actor)
    end
  end

  defp assign_catalog(socket) do
    actor = socket.assigns.current_user

    networks = Groups.list_networks!(actor: actor)
    zones = Groups.list_zones!(actor: actor)
    groups = Groups.list_activities!(actor: actor)

    assign(socket, networks: networks, zones: zones, groups: groups)
  end

  defp assign_profiles(socket) do
    actor = socket.assigns.current_user

    profiles =
      Accounts.list_profiles!(actor: actor)
      |> Ash.load!(:user, authorize?: false)
      |> Enum.sort_by(& &1.name)

    network_leader_ids = leader_ids(Groups.list_network_leaders!(actor: actor), :network_id)
    zone_leader_ids = leader_ids(Groups.list_zone_leaders!(actor: actor), :zone_id)
    group_leader_ids = leader_ids(Groups.list_activity_leaders!(actor: actor), :activity_id)

    assign(socket,
      profiles: profiles,
      network_leader_ids: network_leader_ids,
      zone_leader_ids: zone_leader_ids,
      group_leader_ids: group_leader_ids
    )
  end

  defp leader_ids(leaders, fk) do
    MapSet.new(leaders, &{&1.profile_id, Map.fetch!(&1, fk)})
  end

  defp leads?(leader_ids, profile_id, entity_id), do: MapSet.member?(leader_ids, {profile_id, entity_id})

  def render(assigns) do
    ~H"""
    <div class="max-w-4xl mx-auto mt-10">
      <h1 class="text-xl font-semibold mb-6">Usuarios</h1>

      <ul class="divide-y">
        <li :for={profile <- @profiles} class="py-4">
          <div :if={@editing_id != profile.id} class="flex items-center justify-between">
            <div>
              <span class="font-medium">{profile.name}</span>
              <span class="text-sm opacity-70 ml-2">{profile.user.email}</span>
              <span :if={profile.admin} class="badge badge-sm ml-2">admin</span>
            </div>
            <button phx-click="edit" phx-value-id={profile.id} class="link text-sm">
              Editar
            </button>
          </div>

          <form :if={@editing_id == profile.id} phx-submit="save" class="space-y-2">
            <input type="hidden" name="profile_id" value={profile.id} />
            <input type="text" name="name" value={profile.name} class="input" placeholder="Nombre" />
            <input type="text" name="phone" value={profile.phone} class="input" placeholder="Teléfono" />
            <label class="flex items-center gap-2 text-sm">
              <input type="checkbox" name="admin" checked={profile.admin} class="checkbox" />
              Administrador
            </label>
            <div class="flex gap-2">
              <button type="submit" class="btn btn-primary btn-sm">Guardar</button>
              <button type="button" phx-click="cancel_edit" class="btn btn-soft btn-sm">Cancelar</button>
            </div>
          </form>

          <div class="mt-3 grid grid-cols-3 gap-4 text-sm">
            <div>
              <p class="opacity-70 mb-1">Redes</p>
              <label :for={network <- @networks} class="flex items-center gap-2">
                <input
                  type="checkbox"
                  checked={leads?(@network_leader_ids, profile.id, network.id)}
                  phx-click="toggle_leader"
                  phx-value-scope="network"
                  phx-value-profile_id={profile.id}
                  phx-value-id={network.id}
                  class="checkbox checkbox-sm"
                />
                {network.name}
              </label>
            </div>
            <div>
              <p class="opacity-70 mb-1">Zonas</p>
              <label :for={zone <- @zones} class="flex items-center gap-2">
                <input
                  type="checkbox"
                  checked={leads?(@zone_leader_ids, profile.id, zone.id)}
                  phx-click="toggle_leader"
                  phx-value-scope="zone"
                  phx-value-profile_id={profile.id}
                  phx-value-id={zone.id}
                  class="checkbox checkbox-sm"
                />
                {zone.name}
              </label>
            </div>
            <div>
              <p class="opacity-70 mb-1">Grupos</p>
              <label :for={group <- @groups} class="flex items-center gap-2">
                <input
                  type="checkbox"
                  checked={leads?(@group_leader_ids, profile.id, group.id)}
                  phx-click="toggle_leader"
                  phx-value-scope="group"
                  phx-value-profile_id={profile.id}
                  phx-value-id={group.id}
                  class="checkbox checkbox-sm"
                />
                {group.name}
              </label>
            </div>
          </div>
        </li>
      </ul>
    </div>
    """
  end
end
