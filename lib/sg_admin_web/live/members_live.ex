defmodule SgAdminWeb.MembersLive do
  @moduledoc """
  Roster CRUD for an activity's `Membership`s. Adding a member now means
  picking an existing `Profile` from a dropdown (people not yet in this
  activity), not freeform name/phone/email entry — `Membership` links a
  real `Profile`, it doesn't store contact details itself.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Accounts
  alias SgAdmin.Groups

  def mount(%{"id" => group_id}, _session, socket) do
    actor = socket.assigns.current_user
    group = Groups.get_activity!(group_id, actor: actor)

    {:ok,
     socket
     |> assign(group: group, page_title: "Miembros — #{group.name}")
     |> assign_memberships()
     |> assign_available_profiles()}
  end

  def handle_event("create", %{"profile_id" => profile_id}, socket) when profile_id != "" do
    actor = socket.assigns.current_user

    Groups.create_membership!(
      %{profile_id: profile_id, activity_id: socket.assigns.group.id, role: :member},
      actor: actor
    )

    {:noreply,
     socket
     |> put_flash(:info, "Miembro agregado")
     |> assign_memberships()
     |> assign_available_profiles()}
  end

  def handle_event("create", _params, socket), do: {:noreply, socket}

  def handle_event("toggle_role", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    membership = Enum.find(socket.assigns.memberships, &(&1.id == id))
    new_role = if membership.role == :leader, do: :member, else: :leader

    Groups.update_membership!(membership, %{role: new_role}, actor: actor)

    {:noreply, assign_memberships(socket)}
  end

  def handle_event("toggle_active", %{"id" => id}, socket) do
    actor = socket.assigns.current_user
    membership = Enum.find(socket.assigns.memberships, &(&1.id == id))

    Groups.update_membership!(membership, %{active: !membership.active}, actor: actor)

    {:noreply, assign_memberships(socket)}
  end

  defp assign_memberships(socket) do
    memberships =
      Groups.list_activity_memberships!(
        actor: socket.assigns.current_user,
        query: [filter: [activity_id: socket.assigns.group.id]],
        load: [:profile]
      )
      |> Enum.sort_by(&{!&1.active, &1.profile.name})

    assign(socket, memberships: memberships)
  end

  defp assign_available_profiles(socket) do
    actor = socket.assigns.current_user
    member_profile_ids = MapSet.new(socket.assigns.memberships, & &1.profile_id)

    available_profiles =
      Accounts.list_profiles!(actor: actor)
      |> Enum.reject(&MapSet.member?(member_profile_ids, &1.id))
      |> Enum.sort_by(& &1.name)

    assign(socket, available_profiles: available_profiles)
  end

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title={@group.name}>
      <.link navigate={~p"/groups/#{@group.id}/attendance"} class="link text-sm">
        Tomar asistencia
      </.link>

      <ul class="divide-y mt-6">
        <li :for={membership <- @memberships} class="py-2">
          <div class="flex items-center justify-between">
            <div class="flex items-center gap-2">
              <span class={not membership.active && "opacity-50 line-through"}>
                {membership.profile.name}
              </span>
              <span :if={membership.role == :leader} class="badge badge-sm">líder</span>
            </div>
            <div class="flex gap-2">
              <button phx-click="toggle_role" phx-value-id={membership.id} class="link text-sm">
                {if membership.role == :leader, do: "Quitar liderazgo", else: "Hacer líder"}
              </button>
              <button phx-click="toggle_active" phx-value-id={membership.id} class="link text-sm">
                {if membership.active, do: "Marcar inactivo", else: "Reactivar"}
              </button>
            </div>
          </div>
        </li>
      </ul>

      <h2 class="text-lg font-semibold mt-8 mb-2">Agregar miembro</h2>
      <form phx-submit="create" class="flex gap-2">
        <select name="profile_id" class="select select-bordered flex-1">
          <option value="">Selecciona una persona</option>
          <option :for={profile <- @available_profiles} value={profile.id}>{profile.name}</option>
        </select>
        <.button variant="primary">Agregar</.button>
      </form>
    </Layouts.dashboard>
    """
  end
end
