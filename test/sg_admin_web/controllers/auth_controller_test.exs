defmodule SgAdminWeb.AuthControllerTest do
  @moduledoc """
  Covers `AuthController`'s post-authentication behavior: the flash message
  and redirect chosen for each sign-in/confirm/reset activity and failure
  reason, plus the real `/sign-out` route clearing the session.
  """
  use SgAdminWeb.ConnCase, async: true

  alias SgAdmin.Accounts.User
  alias SgAdminWeb.AuthController

  defp create_user! do
    Ash.Seed.seed!(User, %{email: "user-#{System.unique_integer()}@example.com"})
  end

  # `success/4` calls `store_in_session/2`, which (for this app's token
  # config) reads `user.__metadata__.token` — same real token the actual
  # auth strategies would attach, mirroring `ConnCase.log_in_user/2`.
  defp user_with_token!(user) do
    {:ok, token, _claims} = AshAuthentication.Jwt.token_for_user(user)
    %{user | __metadata__: %{token: token}}
  end

  defp conn_with_flash(conn) do
    conn
    |> Plug.Test.init_test_session(%{})
    |> Phoenix.Controller.fetch_flash([])
  end

  describe "success/4" do
    test "signs the user in and redirects to '/' by default", %{conn: conn} do
      user = create_user!() |> user_with_token!()

      conn =
        conn
        |> conn_with_flash()
        |> AuthController.success(:sign_in, user, nil)

      assert redirected_to(conn) == "/"
      assert conn.assigns.current_user.id == user.id
      assert Phoenix.Flash.get(conn.assigns.flash, :info) == "You are now signed in"
    end

    test "redirects to the session's return_to path and clears it", %{conn: conn} do
      user = create_user!() |> user_with_token!()

      conn =
        conn
        |> conn_with_flash()
        |> Plug.Conn.put_session(:return_to, "/groups/some-id/members")
        |> AuthController.success(:sign_in, user, nil)

      assert redirected_to(conn) == "/groups/some-id/members"
      assert get_session(conn, :return_to) == nil
    end

    test "uses the confirmation-specific message for a confirm activity", %{conn: conn} do
      user = create_user!() |> user_with_token!()

      conn =
        conn
        |> conn_with_flash()
        |> AuthController.success({:confirm_new_user, :confirm}, user, nil)

      assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
               "Your email address has now been confirmed"
    end

    test "uses the password-reset-specific message for a reset activity", %{conn: conn} do
      user = create_user!() |> user_with_token!()

      conn =
        conn
        |> conn_with_flash()
        |> AuthController.success({:password, :reset}, user, nil)

      assert Phoenix.Flash.get(conn.assigns.flash, :info) ==
               "Your password has successfully been reset"
    end
  end

  describe "failure/3" do
    test "shows a generic message and redirects to /sign-in by default", %{conn: conn} do
      conn =
        conn
        |> conn_with_flash()
        |> AuthController.failure(:sign_in, :invalid_credentials)

      assert redirected_to(conn) == "/sign-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) == "Incorrect email or password"
    end

    test "explains an unconfirmed account signing in another way", %{conn: conn} do
      reason = %AshAuthentication.Errors.AuthenticationFailed{
        caused_by: %Ash.Error.Forbidden{
          errors: [%AshAuthentication.Errors.CannotConfirmUnconfirmedUser{}]
        }
      }

      conn =
        conn
        |> conn_with_flash()
        |> AuthController.failure(:sign_in, reason)

      assert redirected_to(conn) == "/sign-in"

      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~
               "have not confirmed your account"
    end

    test "explains that confirmation is required to link a new provider", %{conn: conn} do
      reason = %AshAuthentication.Errors.AuthenticationFailed{
        caused_by: %AshAuthentication.Errors.ConfirmationRequired{}
      }

      conn =
        conn
        |> conn_with_flash()
        |> AuthController.failure(:sign_in, reason)

      assert redirected_to(conn) == "/sign-in"
      assert Phoenix.Flash.get(conn.assigns.flash, :error) =~ "confirm it to finish linking"
    end
  end

  describe "sign_out/2 (real route)" do
    test "clears the session and redirects to '/' by default", %{conn: conn} do
      user = create_user!()

      conn =
        conn
        |> log_in_user(user)
        |> delete(~p"/sign-out")

      assert redirected_to(conn) == "/"
      assert get_session(conn, :return_to) == nil
    end
  end
end
