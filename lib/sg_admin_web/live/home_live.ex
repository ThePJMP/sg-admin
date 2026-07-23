defmodule SgAdminWeb.HomeLive do
  use SgAdminWeb, :live_view

  alias SgAdmin.Groups

  def mount(_params, _session, socket) do
    profile = socket.assigns.current_profile

    groups =
      Groups.list_activities_led_by!(
        actor: socket.assigns.current_user,
        query: [filter: [leaders: [id: profile.id]]]
      )

    socket =
      case groups do
        [group] -> push_navigate(socket, to: ~p"/groups/#{group.id}/attendance")
        _ -> assign(socket, groups: groups)
      end

    {:ok, socket}
  end

  def render(%{groups: _} = assigns) do
    ~H"""
    <div class="max-w-md mx-auto mt-16">
      <h1 class="text-xl font-semibold mb-4">Elige un grupo</h1>
      <ul class="space-y-2">
        <li :for={group <- @groups}>
          <.link navigate={~p"/groups/#{group.id}/attendance"} class="link">
            {group.name}
          </.link>
        </li>
      </ul>
      <p :if={@groups == []} class="text-sm opacity-70">
        No lideras ningún grupo todavía. Contacta a un administrador.
      </p>
    </div>
    """
  end

  def render(assigns), do: ~H""
end
