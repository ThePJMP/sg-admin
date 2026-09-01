defmodule SgAdminWeb.AdminBadgesHook do
  @moduledoc """
  Assigns `@admin_health` (the `SgAdmin.Groups.SystemHealth` report) on every
  admin LiveView, so the sidebar can show the red pending-count pills
  (`design_handoff_admin` §1) and `AdminLive` can render the "Cosas que
  arreglar" list from the same single pass.
  """
  import Phoenix.Component

  alias SgAdmin.Groups.SystemHealth

  def on_mount(:default, _params, _session, socket) do
    {:cont,
     assign_new(socket, :admin_health, fn ->
       SystemHealth.report(socket.assigns.current_user)
     end)}
  end
end
