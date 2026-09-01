defmodule SgAdminWeb.AdminUsersLive do
  @moduledoc """
  Admin-only list of users (`Profile`s with a linked login `User`). Uses
  `Cinder.collection` for a proper table with search/filter instead of a
  hand-rolled list; each row navigates to `AdminUserLive` where profile data
  and leadership assignment (network/zone/group) are edited. Roster-only
  profiles (no linked `User`, added directly from an activity's member list)
  are excluded here — see `MembersLive` for those.
  """
  use SgAdminWeb, :live_view

  require Ash.Query

  alias SgAdmin.Accounts.Profile

  def mount(_params, _session, socket) do
    {:ok, assign(socket, page_title: "Usuarios")}
  end

  def render(assigns) do
    ~H"""
    <Layouts.admin
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      page_title="Usuarios y roles"
      active={:users}
      badges={@admin_health.badges}
    >
      <Cinder.collection
        query={Profile |> Ash.Query.filter(not is_nil(user_id))}
        actor={@current_user}
        query_opts={[load: [:user]]}
        theme="daisy_ui"
        click={fn profile -> JS.navigate(~p"/admin/users/#{profile.id}") end}
      >
        <:col :let={profile} field="name" filter sort search>
          <.person_link profile={profile} />
        </:col>
        <:col :let={profile} field="user.email" label="Email" search>{profile.user.email}</:col>
        <:col :let={profile} field="admin" filter label="Admin">
          <span :if={profile.admin} class="badge badge-sm">admin</span>
        </:col>
      </Cinder.collection>
    </Layouts.admin>
    """
  end
end
