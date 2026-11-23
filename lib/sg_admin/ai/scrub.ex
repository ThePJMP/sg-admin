defmodule SgAdmin.AI.Scrub do
  @moduledoc """
  Saneador para los pocos textos libres que sí viajan a la IA (nombre del
  grupo, título del evento, etapa, fuente): los escribe un admin y podrían
  llevar un teléfono o un correo. También revisa la respuesta del modelo.
  """

  @placeholder "[omitido]"
  @url ~r{(?:https?://|www\.)\S+}iu
  @email ~r/[\w.+-]+@[\w-]+(?:\.[\w-]+)+/u
  # Secuencias de dígitos con separadores; solo cuentan como teléfono con ≥ 8 dígitos.
  @phone ~r/\+?\(?\d[\d\s().-]{6,}\d/u
  @min_phone_digits 8

  @doc "Reemplaza URLs, correos y teléfonos por `[omitido]`."
  def text(nil), do: nil

  def text(text) when is_binary(text) do
    text
    |> then(&Regex.replace(@url, &1, @placeholder))
    |> then(&Regex.replace(@email, &1, @placeholder))
    |> then(
      &Regex.replace(@phone, &1, fn match -> if phone?(match), do: @placeholder, else: match end)
    )
  end

  @doc "¿Trae el texto un teléfono, un correo o una URL?"
  def contact_data?(text) when is_binary(text) do
    Regex.match?(@url, text) or Regex.match?(@email, text) or
      @phone |> Regex.scan(text) |> Enum.any?(fn [match] -> phone?(match) end)
  end

  defp phone?(match),
    do: match |> String.replace(~r/\D/, "") |> String.length() >= @min_phone_digits
end
