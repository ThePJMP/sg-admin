defmodule SgAdminWeb.AuthOverrides do
  @moduledoc """
  Textos en español y estilos daisyUI para las pantallas de acceso de
  AshAuthentication.Phoenix (solo se usa magic link; ver `router.ex`).

  Los overrides van antes que `Overrides.Default`, así que solo se declara lo
  que cambia. Referencia:
  https://hexdocs.pm/ash_authentication_phoenix/ui-overrides.html
  """

  use AshAuthentication.Phoenix.Overrides

  alias AshAuthentication.Phoenix.{
    ConfirmLive,
    MagicSignInLive,
    ResetLive,
    SignInLive,
    SignOutLive
  }

  alias AshAuthentication.Phoenix.Components

  @page_class "grid min-h-screen place-items-center bg-base-100 px-4"

  override SignInLive do
    set :root_class, @page_class
  end

  override SignOutLive do
    set :root_class, @page_class
  end

  override MagicSignInLive do
    set :root_class, @page_class
  end

  override ConfirmLive do
    set :root_class, @page_class
  end

  override ResetLive do
    set :root_class, @page_class
  end

  override Components.SignIn do
    set :root_class, "flex w-full max-w-sm flex-col justify-center py-12"
    set :strategy_class, "w-full"
    set :authentication_error_container_class, "text-center text-error"
  end

  # Sin imágenes: el logo por defecto vive en ash-hq.org (dependencia externa,
  # sin `alt`). El nombre de la app como texto es accesible y funciona offline.
  override Components.Banner do
    set :root_class, "mb-6 flex w-full flex-col items-center gap-1 text-center"
    set :href_url, nil
    set :image_url, nil
    set :dark_image_url, nil
    set :text_class, "text-2xl font-extrabold tracking-tight"
    set :text, "SG Admin"
  end

  override Components.MagicLink do
    set :root_class, "mt-2"
    set :label_class, "mb-4 text-lg font-bold tracking-tight"
    set :disable_button_text, "Enviando…"

    set :request_flash_text,
        "Si el correo está registrado, te enviaremos un enlace para entrar en unos minutos."
  end

  override Components.MagicLink.Input do
    set :submit_label, "Entrar a SG Admin"
    set :submit_class, "btn btn-primary mt-4 w-full"
    set :remember_me_input_label, "Mantener la sesión iniciada"
    set :checkbox_class, "checkbox checkbox-sm mr-2"
    set :checkbox_label_class, "text-sm"
  end

  override Components.Password.Input do
    set :field_class, "mb-2"
    set :label_class, "mb-1 block text-sm font-semibold"
    set :submit_class, "btn btn-primary mt-4 w-full"
    set :identity_input_label, "Correo electrónico"
    set :password_input_label, "Contraseña"
    set :password_confirmation_input_label, "Confirmar contraseña"

    set :input_class, "input input-bordered w-full"
    set :input_class_with_error, "input input-bordered input-error w-full"
    set :error_ul, "mt-1 text-sm text-error"
    set :error_li, nil
  end

  override Components.Flash do
    set :message_class_info,
        "fixed right-2 top-2 z-50 mr-2 w-80 rounded-lg bg-base-200 p-3 text-sm text-base-content shadow sm:w-96"

    set :message_class_error,
        "fixed right-2 top-2 z-50 mr-2 w-80 rounded-lg bg-error p-3 text-sm text-error-content shadow sm:w-96"
  end
end
