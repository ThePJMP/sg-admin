defmodule SgAdminWeb.ContactLinks do
  @moduledoc """
  `wa.me` click-to-chat links with a fixed set of Spanish templates
  (`design_handoff_asistencia` ETAPA_9.md §5d). Configurable templates per
  `Organization` are explicitly out of scope for 9b (§9 "Abierto").
  """

  @templates %{
    first_contact:
      "Hola {name}, soy {leader} de {group}. ¡Qué gusto que nos visitaste! ¿Cómo estás?",
    follow_up:
      "Hola {name}, te escribe {leader}. Hace tiempo no te vemos por {group}, ¿todo bien?",
    invite: "Hola {name}, tenemos reunión en {group}. ¡Te esperamos!"
  }

  @doc """
  Builds a `https://wa.me/<e164>?text=<plantilla interpolada>` link. `phone`
  is expected already E.164-normalized (`Changes.NormalizePhone`).
  `assigns` supplies `:name`, `:leader`, `:group` for interpolation —
  missing keys are left as literal `{placeholders}`.
  """
  def whatsapp(phone, template_key, assigns) when is_map_key(@templates, template_key) do
    text =
      @templates
      |> Map.fetch!(template_key)
      |> interpolate(assigns)
      |> URI.encode_www_form()

    "https://wa.me/#{digits(phone)}?text=#{text}"
  end

  @doc """
  `https://wa.me/<dígitos>?text=<texto libre>` — para un mensaje que el líder
  ya escribió o editó (p. ej. el sugerido con IA), sin plantilla.
  """
  def whatsapp_text(phone, text) when is_binary(text),
    do: "https://wa.me/#{digits(phone)}?text=#{URI.encode_www_form(text)}"

  @doc "The fixed template body for `template_key`, before interpolation — for logging (e.g. the Activity body)."
  def template(template_key), do: Map.fetch!(@templates, template_key)

  defp interpolate(text, assigns) do
    Regex.replace(~r/\{(\w+)\}/, text, fn whole, key ->
      case Map.get(assigns, String.to_existing_atom(key)) do
        nil -> whole
        value -> to_string(value)
      end
    end)
  end

  defp digits(phone), do: String.replace(to_string(phone), ~r/[^0-9]/, "")
end
