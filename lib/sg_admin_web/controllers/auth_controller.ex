defmodule SgAdminWeb.AuthController do
  use SgAdminWeb, :controller
  use AshAuthentication.Phoenix.Controller

  def success(conn, activity, user, _token) do
    return_to = get_session(conn, :return_to) || ~p"/"

    message =
      case activity do
        {:confirm_new_user, :confirm} -> "Tu correo quedó confirmado"
        {:password, :reset} -> "Tu contraseña se restableció"
        _ -> "Sesión iniciada"
      end

    conn
    |> delete_session(:return_to)
    |> store_in_session(user)
    # If your resource has a different name, update the assign name here (i.e :current_admin)
    |> assign(:current_user, user)
    |> put_flash(:info, message)
    |> redirect(to: return_to)
  end

  def failure(conn, activity, reason) do
    message =
      case {activity, reason} do
        {_,
         %AshAuthentication.Errors.AuthenticationFailed{
           caused_by: %Ash.Error.Forbidden{
             errors: [%AshAuthentication.Errors.CannotConfirmUnconfirmedUser{}]
           }
         }} ->
          """
          Ya entraste de otra forma, pero no has confirmado tu cuenta.
          Puedes confirmarla con el enlace que te enviamos o restableciendo tu contraseña.
          """

        {_,
         %AshAuthentication.Errors.AuthenticationFailed{
           caused_by: %AshAuthentication.Errors.ConfirmationRequired{}
         }} ->
          """
          Ya existe una cuenta con este correo. Te enviamos un enlace a esa
          dirección: confírmalo para terminar de vincular este acceso a tu cuenta.
          """

        _ ->
          "Correo o contraseña incorrectos"
      end

    conn
    |> put_flash(:error, message)
    |> redirect(to: ~p"/sign-in")
  end

  def sign_out(conn, _params) do
    return_to = get_session(conn, :return_to) || ~p"/"

    conn
    |> clear_session(:sg_admin)
    |> put_flash(:info, "Sesión cerrada")
    |> redirect(to: return_to)
  end
end
