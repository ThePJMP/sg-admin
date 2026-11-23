defmodule SgAdmin.AI do
  @moduledoc """
  Configuración de las funciones con IA (`docs/PLAN_MENSAJE_SUGERIDO_IA.md`).

  Todo se lee de `config :sg_admin, SgAdmin.AI` (ver `config/runtime.exs`):
  `:api_key`, `:model`, `:rate_limit` (`{límite, ventana_ms}`) y
  `:req_options` (solo en test, para `Req.Test`). Sin `api_key` la función
  no aparece en la interfaz.
  """

  @default_rate_limit {20, :timer.hours(1)}

  def config, do: Application.get_env(:sg_admin, __MODULE__, [])

  @doc "¿Hay llave de API? Sin ella no se muestra «Sugerir mensaje»."
  def enabled?, do: present?(config()[:api_key])

  @doc "Opciones para `SgAdmin.AI.Anthropic.complete/3`."
  def client_opts, do: Keyword.take(config(), [:api_key, :model, :req_options])

  @doc "`{límite, ventana_ms}` de sugerencias por usuario."
  def rate_limit, do: Keyword.get(config(), :rate_limit, @default_rate_limit)

  @doc false
  def present?(value) when is_binary(value), do: String.trim(value) != ""
  def present?(_value), do: false
end
