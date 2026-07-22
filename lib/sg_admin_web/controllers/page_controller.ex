defmodule SgAdminWeb.PageController do
  use SgAdminWeb, :controller

  def home(conn, _params) do
    render(conn, :home)
  end
end
