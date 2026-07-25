defmodule SgAdminWeb.MembersLive do
  @moduledoc """
  Roster CRUD for an activity's `Membership`s. Adding a member means either
  picking an existing `Profile` from a dropdown (people not yet in this
  activity), or creating a new roster-only `Profile` (no linked `User`)
  inline via "Nueva persona" — see `Accounts.create_roster_member`.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Accounts
  alias SgAdmin.Groups

  def mount(%{"id" => group_id}, _session, socket) do
    actor = socket.assigns.current_user
    group = Groups.get_group!(group_id, actor: actor)

    tracked_events =
      Groups.list_events!(
        actor: actor,
        query: [filter: [group_id: group.id, tracks_attendance?: true]]
      )

    {:ok,
     socket
     |> assign(
       group: group,
       tracked_events: tracked_events,
       page_title: "Miembros — #{group.name}",
       new_person?: false
     )
     |> assign_memberships()
     |> assign_available_profiles()}
  end

  def handle_event("toggle_new_person", _params, socket) do
    {:noreply, assign(socket, new_person?: !socket.assigns.new_person?)}
  end

  def handle_event("create", %{"new_name" => name}, socket) when name != "" do
    actor = socket.assigns.current_user

    profile =
      Accounts.create_roster_member!(%{name: name}, actor: actor)

    Groups.create_membership!(
      %{profile_id: profile.id, group_id: socket.assigns.group.id, role: :member},
      actor: actor
    )

    {:noreply,
     socket
     |> put_flash(:info, "Miembro agregado")
     |> assign(new_person?: false)
     |> assign_memberships()
     |> assign_available_profiles()
     |> push_event("close_modal", %{id: "add_member_modal"})}
  end

  def handle_event("create", %{"profile_id" => profile_id}, socket) when profile_id != "" do
    actor = socket.assigns.current_user

    Groups.create_membership!(
      %{profile_id: profile_id, group_id: socket.assigns.group.id, role: :member},
      actor: actor
    )

    {:noreply,
     socket
     |> put_flash(:info, "Miembro agregado")
     |> assign_memberships()
     |> assign_available_profiles()
     |> push_event("close_modal", %{id: "add_member_modal"})}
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
      Groups.list_group_memberships!(
        actor: socket.assigns.current_user,
        query: [filter: [group_id: socket.assigns.group.id]],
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
      <div class="card bg-base-100 shadow-sm max-w-3xl mx-auto">
        <div class="card-body">
          <div class="flex items-start justify-between gap-4">
            <div>
              <p class="text-xs font-semibold tracking-wide text-primary uppercase">
                Miembros
              </p>
              <h1 class="text-xl font-bold">{@group.name}</h1>
            </div>
            <button type="button" onclick="add_member_modal.showModal()" class="btn btn-primary btn-sm">
              Agregar miembro
            </button>
          </div>

          <div class="flex flex-wrap gap-2 mt-4">
            <.link
              :for={event <- @tracked_events}
              navigate={~p"/events/#{event.id}/dashboard"}
              class="btn btn-soft btn-sm"
            >
              Panel · {event.title || "Evento"}
            </.link>
            <.link navigate={~p"/groups/#{@group.id}/attendance"} class="btn btn-soft btn-sm">
              Tomar asistencia
            </.link>
          </div>

          <p :if={@memberships == []} class="text-center opacity-60 py-10">
            Sin miembros todavía
          </p>

          <ul :if={@memberships != []} class="divide-y mt-4">
            <li :for={membership <- @memberships} class="py-3">
              <div class="flex items-center justify-between">
                <div class="flex items-center gap-2">
                  <span class={not membership.active && "opacity-50 line-through"}>
                    {membership.profile.name}
                  </span>
                  <span :if={membership.role == :leader} class="badge badge-sm">líder</span>
                </div>
                <div class="flex gap-2">
                  <button
                    phx-click="toggle_role"
                    phx-value-id={membership.id}
                    class="btn btn-ghost btn-xs"
                  >
                    {if membership.role == :leader, do: "Quitar liderazgo", else: "Hacer líder"}
                  </button>
                  <button
                    phx-click="toggle_active"
                    phx-value-id={membership.id}
                    class="btn btn-ghost btn-xs"
                  >
                    {if membership.active, do: "Marcar inactivo", else: "Reactivar"}
                  </button>
                </div>
              </div>
            </li>
          </ul>
        </div>
      </div>

      <.modal id="add_member_modal" title="Agregar miembro">
        <form phx-submit="create" class="flex flex-col gap-3">
          <select :if={!@new_person?} name="profile_id" class="select w-full">
            <option value="">Selecciona una persona</option>
            <option :for={profile <- @available_profiles} value={profile.id}>{profile.name}</option>
          </select>
          <input
            :if={@new_person?}
            type="text"
            name="new_name"
            placeholder="Nombre de la nueva persona"
            class="input w-full"
          />
          <div class="flex items-center justify-between">
            <button type="button" phx-click="toggle_new_person" class="link text-sm">
              {if @new_person?, do: "Elegir de la lista", else: "Nueva persona"}
            </button>
            <.button variant="primary">Agregar</.button>
          </div>
        </form>
      </.modal>
    </Layouts.dashboard>
    """
  end
end
