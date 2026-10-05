defmodule SgAdminWeb.DevMailboxLinkTest do
  @moduledoc """
  The "open the mailbox" shortcut on the sign-in screen is a dev convenience:
  it must not exist wherever `/dev/mailbox` doesn't (test, prod).
  """
  use SgAdminWeb.ConnCase, async: true

  test "the sign-in page has no mailbox shortcut outside dev", %{conn: conn} do
    html = conn |> get(~p"/sign-in") |> html_response(200)

    refute html =~ "dev-mailbox-link"
    refute html =~ "/dev/mailbox"
  end

  test "show_dev_mailbox?/1 is false when dev routes are off" do
    refute SgAdminWeb.Layouts.show_dev_mailbox?(%{request_path: "/sign-in"})
  end
end
