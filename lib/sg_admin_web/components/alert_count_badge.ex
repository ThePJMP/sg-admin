defmodule SgAdminWeb.AlertCountBadge do
  @moduledoc """
  The red "Alertas · N" pill in the navigation: how many people still need a
  contact (`AbsenceBoard` `needs_contact` — flagged, no open case, not yet
  reached) inside the subtree the current profile leads, the same number the
  Alertas header shows.

  A `LiveComponent` so no LiveView has to carry the count: it loads with
  `assign_async` (the engine reads a few weeks of attendance, which must not
  hold up the page) and renders nothing while loading, on failure, or at zero.
  The layout renders one instance per nav (sidebar and mobile bar), so each
  navigation costs two engine runs.
  """
  use SgAdminWeb, :live_component

  alias SgAdmin.FollowUp.AbsenceBoard
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup

  @impl true
  def update(%{profile_id: profile_id} = assigns, socket) do
    socket = assign(socket, id: assigns.id, class: assigns[:class])

    if socket.assigns[:profile_id] == profile_id do
      {:ok, socket}
    else
      {:ok,
       socket
       |> assign(:profile_id, profile_id)
       |> assign_async(:count, fn -> {:ok, %{count: load_count(profile_id)}} end)}
    end
  end

  # `config :sg_admin, load_nav_alert_count?: false` (test.exs) skips the query.
  defp load_count(profile_id) do
    if Application.get_env(:sg_admin, :load_nav_alert_count?, true),
      do: count(profile_id),
      else: 0
  end

  @doc "Number of flagged people under the groups `profile_id` leads."
  def count(profile_id) do
    profile_id
    |> ActorManagesMembershipGroup.managed_group_ids()
    |> Enum.uniq()
    |> AbsenceBoard.build(nil)
    |> then(& &1.counts.needs_contact)
  end

  @impl true
  def render(assigns) do
    ~H"""
    <span id={@id}>
      <.async_result :let={count} assign={@count}>
        <span
          :if={count > 0}
          class={[
            "flex-none rounded-full bg-primary px-1.5 py-0.5 text-[10px] font-bold leading-none text-primary-content",
            @class
          ]}
          aria-label={"#{count} alertas"}
        >
          {count}
        </span>
        <:loading></:loading>
        <:failed></:failed>
      </.async_result>
    </span>
    """
  end
end
