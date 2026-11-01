defmodule SgAdminWeb.AuthText do
  @moduledoc """
  Traducción al español de los textos de AshAuthentication.Phoenix que salen
  de nombres de acción o mensajes de validación y no se pueden cambiar con un
  override (p. ej. el botón "Request magic link"). Se conecta con
  `gettext_fn: {SgAdminWeb.AuthText, :translate}` en el router.

  Lo que no está en el mapa se devuelve sin traducir.
  """

  @translations %{
    "Request magic link" => "Enviarme un enlace de acceso",
    "Sign in" => "Entrar a SG Admin",
    "Sign out" => "Cerrar sesión",
    "Email" => "Correo electrónico",
    "is required" => "es obligatorio",
    "is invalid" => "no es válido",
    "has already been taken" => "ya está en uso"
  }

  @spec translate(String.t(), keyword) :: String.t()
  def translate(msgid, bindings \\ []) do
    @translations
    |> Map.get(msgid, msgid)
    |> interpolate(bindings)
  end

  defp interpolate(text, bindings) do
    Enum.reduce(bindings, text, fn {key, value}, acc ->
      String.replace(acc, "%{#{key}}", value |> List.wrap() |> Enum.join(", "))
    end)
  end
end
