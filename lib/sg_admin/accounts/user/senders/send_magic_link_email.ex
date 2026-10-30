defmodule SgAdmin.Accounts.User.Senders.SendMagicLinkEmail do
  @moduledoc """
  Sends a magic link email
  """

  use AshAuthentication.Sender
  use SgAdminWeb, :verified_routes

  import Swoosh.Email, only: [to: 2, subject: 2, html_body: 2]
  alias SgAdmin.Mailer

  @impl true
  def send(user_or_email, token, _) do
    # if you get a user, its for a user that already exists.
    # if you get an email, then the user does not yet exist.

    email =
      case user_or_email do
        %{email: email} -> email
        email -> email
      end

    Mailer.new_email()
    |> to(to_string(email))
    |> subject("Tu enlace de acceso")
    |> html_body(body(token: token, email: email))
    |> Mailer.deliver!()
  end

  defp body(params) do
    link = url(~p"/magic_link/#{params[:token]}")
    email = params[:email] |> to_string() |> Plug.HTML.html_escape()

    """
    <p>Hola, #{email}. Entra con este enlace:</p>
    <p><a href="#{link}">#{link}</a></p>
    """
  end
end
