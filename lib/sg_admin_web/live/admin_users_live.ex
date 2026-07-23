defmodule SgAdminWeb.AdminUsersLive do
  @moduledoc """
  Admin-only list of users (`Profile`s). Uses `Cinder.collection` for a
  proper table with search/filter instead of a hand-rolled list; each row
  navigates to `AdminUserLive` where profile data and leadership
  assignment (network/zone/group) are edited.
  """
  use SgAdminWeb, :live_view

  alias SgAdmin.Accounts.Profile

  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Usuarios")}
  end

  def render(assigns) do
    ~H"""
    <Layouts.dashboard flash={@flash} current_profile={@current_profile} page_title="Usuarios">
      <Cinder.collection
        resource={Profile}
        actor={@current_user}
        query_opts={[load: [:user]]}
        theme="daisy_ui"
        click={fn profile -> JS.navigate(~p"/admin/users/#{profile.id}") end}
      >
        <:col :let={profile} field="name" filter sort search>{profile.name}</:col>
        <:col :let={profile} field="user.email" label="Email" search>{profile.user.email}</:col>
        <:col :let={profile} field="admin" filter label="Admin">
          <span :if={profile.admin} class="badge badge-sm">admin</span>
        </:col>
      </Cinder.collection>
    </Layouts.dashboard>
    """
  end
end
