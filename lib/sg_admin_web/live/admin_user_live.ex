defmodule SgAdminWeb.AdminUserLive do
  @moduledoc """
  Admin-only detail view for a single user (`Profile`): edit contact info,
  toggle the admin flag, and assign/remove leadership over `Group`s. Reached
  by clicking a row in `AdminUsersLive`. See `ProfileLive` for the
  non-admin-only counterpart (self-service and leader access).
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Accounts
  alias SgAdmin.Groups

  def mount(%{"id" => id}, _session, socket) do
    {:ok,
     socket
     |> assign(editing: false)
     |> assign_catalog()
     |> assign_profile(id)
     |> assign_memberships()}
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
      %{
        first_name: params["first_name"],
        paternal_last_name: params["paternal_last_name"],
        maternal_last_name: params["maternal_last_name"],
        phone: params["phone"],
        date_of_birth: blank_to_nil(params["date_of_birth"]),
        occupation: params["occupation"],
        address: params["address"]
      },
      actor: actor
    )

    Accounts.set_profile_admin!(socket.assigns.profile, %{admin: Map.has_key?(params, "admin")},
      actor: actor
    )

    {:noreply,
     socket
     |> put_flash(:info, "Usuario actualizado")
     |> assign(editing: false)
     |> assign_profile(socket.assigns.profile.id)}
  end

  def handle_event("toggle_leader", %{"scope" => "group", "id" => group_id}, socket) do
    actor = socket.assigns.current_user
    profile_id = socket.assigns.profile.id

    toggle_leader(profile_id, group_id, actor)

    {:noreply, assign_profile(socket, profile_id)}
  end

  defp toggle_leader(profile_id, group_id, actor) do
    case Ash.get(Groups.Membership, %{profile_id: profile_id, group_id: group_id}, actor: actor) do
      {:ok, %{role: :leader} = membership} ->
        Ash.destroy!(membership, actor: actor)

      {:ok, membership} ->
        Groups.update_membership!(membership, %{role: :leader}, actor: actor)

      _ ->
        Groups.create_membership!(%{profile_id: profile_id, group_id: group_id, role: :leader},
          actor: actor
        )
    end
  end

  defp assign_catalog(socket) do
    actor = socket.assigns.current_user

    groups = Groups.list_groups!(actor: actor)

    assign(socket, groups: groups)
  end

  defp assign_profile(socket, id) do
    actor = socket.assigns.current_user

    profile =
      Accounts.get_profile!(id, actor: actor)
      |> Ash.load!(:user, authorize?: false)

    leader_group_ids =
      leader_ids(
        Groups.list_group_memberships!(
          actor: actor,
          query: [filter: [profile_id: id, role: :leader]]
        ),
        :group_id
      )

    assign(socket,
      profile: profile,
      page_title: profile.name,
      leader_group_ids: leader_group_ids
    )
  end

  defp assign_memberships(socket) do
    actor = socket.assigns.current_user

    memberships =
      Groups.list_group_memberships!(
        actor: actor,
        query: [filter: [profile_id: socket.assigns.profile.id]],
        load: [:group]
      )
      |> Enum.sort_by(&{!&1.active, &1.group.name})

    assign(socket, memberships: memberships)
  end

  defp leader_ids(leaders, fk), do: MapSet.new(leaders, &Map.fetch!(&1, fk))

  defp leads?(leader_ids, entity_id), do: MapSet.member?(leader_ids, entity_id)

  defp blank_to_nil(""), do: nil
  defp blank_to_nil(value), do: value

  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      page_title={@profile.name}
      active={:users}
      badges={@admin_health.badges}
      back={~p"/admin/users"}
      back_label="Usuarios y roles"
    >
      <div class="max-w-md">
        <div :if={!@editing} class="flex items-center justify-between">
          <div>
            <span :if={@profile.user} class="text-sm opacity-70">{@profile.user.email}</span>
            <span :if={!@profile.user} class="text-sm opacity-50 italic">Sin cuenta (solo en el roster)</span>
            <span :if={@profile.admin} class="badge badge-sm ml-2">admin</span>
            <p :if={@profile.phone} class="text-sm opacity-70 mt-1">Teléfono: {@profile.phone}</p>
            <p :if={@profile.date_of_birth} class="text-sm opacity-70">
              Fecha de nacimiento: {Calendar.strftime(@profile.date_of_birth, "%d/%m/%Y")}
            </p>
            <p :if={@profile.occupation} class="text-sm opacity-70">
              Ocupación: {@profile.occupation}
            </p>
            <p :if={@profile.address} class="text-sm opacity-70">Domicilio: {@profile.address}</p>
          </div>
          <button phx-click="edit" class="link text-sm">Editar</button>
        </div>

        <form :if={@editing} phx-submit="save" class="space-y-2">
          <input
            type="text"
            name="first_name"
            value={@profile.first_name}
            class="input w-full"
            placeholder="Nombre(s)"
          />
          <input
            type="text"
            name="paternal_last_name"
            value={@profile.paternal_last_name}
            class="input w-full"
            placeholder="Apellido paterno"
          />
          <input
            type="text"
            name="maternal_last_name"
            value={@profile.maternal_last_name}
            class="input w-full"
            placeholder="Apellido materno"
          />
          <input type="date" name="date_of_birth" value={@profile.date_of_birth} class="input w-full" />
          <input
            type="text"
            name="occupation"
            value={@profile.occupation}
            class="input w-full"
            placeholder="Ocupación"
          />
          <input
            type="text"
            name="phone"
            value={@profile.phone}
            class="input w-full"
            placeholder="Teléfono"
          />
          <textarea name="address" class="textarea w-full" placeholder="Domicilio">{@profile.address}</textarea>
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

      <div class="mt-8 max-w-3xl">
        <p class="opacity-70 mb-3 font-medium">Grupos</p>
        <p :if={@memberships == []} class="text-center opacity-60 py-6">Sin grupos todavía</p>
        <ul :if={@memberships != []} class="divide-y">
          <li :for={membership <- @memberships} class="py-2 flex items-center justify-between">
            <span class={not membership.active && "opacity-50 line-through"}>{membership.group.name}</span>
            <span :if={membership.role == :leader} class="badge badge-sm">líder</span>
          </li>
        </ul>
      </div>

      <div class="mt-8 max-w-3xl">
        <p class="opacity-70 mb-3 font-medium">Liderazgos</p>
        <div class="space-y-2">
          <label :for={group <- @groups} class="flex items-center gap-2 py-1">
            <input
              type="checkbox"
              checked={leads?(@leader_group_ids, group.id)}
              phx-click="toggle_leader"
              phx-value-scope="group"
              phx-value-id={group.id}
              class="checkbox checkbox-sm"
            />
            <span class="text-sm">{group.name}</span>
          </label>
        </div>
      </div>
    </Layouts.admin>
    """
  end
end
