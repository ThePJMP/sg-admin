defmodule SgAdmin.AI.Anthropic do
  @moduledoc """
  Cliente mínimo de la API de Mensajes de Anthropic (`POST /v1/messages`).

  Una sola llamada, sin streaming ni reintentos: el líder está esperando con
  la pantalla abierta, así que un error se muestra de inmediato y la
  plantilla fija sigue disponible.
  """

  @base_url "https://api.anthropic.com"
  @api_version "2023-06-01"
  @default_model "claude-sonnet-5-5"
  @max_tokens 300
  @timeout :timer.seconds(15)

  @doc """
  Pide a Claude una respuesta de texto. Opciones (por defecto, las de
  `SgAdmin.AI.client_opts/0`): `:api_key`, `:model`, `:req_options`.
  """
  @spec complete(String.t(), String.t(), keyword()) :: {:ok, String.t()} | {:error, term()}
  def complete(system, user, opts \\ []) do
    opts = Keyword.merge(SgAdmin.AI.client_opts(), opts)

    if SgAdmin.AI.present?(opts[:api_key]) do
      opts |> request(system, user) |> Req.request() |> handle_response()
    else
      {:error, :disabled}
    end
  end

  defp request(opts, system, user) do
    Req.new(
      method: :post,
      base_url: @base_url,
      url: "/v1/messages",
      headers: [{"x-api-key", opts[:api_key]}, {"anthropic-version", @api_version}],
      json: %{
        model: opts[:model] || @default_model,
        max_tokens: @max_tokens,
        system: system,
        messages: [%{role: "user", content: user}]
      },
      receive_timeout: @timeout,
      retry: false
    )
    |> Req.merge(opts[:req_options] || [])
  end

  defp handle_response({:ok, %Req.Response{status: 200, body: %{"content" => content}}}) do
    text =
      content
      |> Enum.filter(&match?(%{"type" => "text"}, &1))
      |> Enum.map_join(& &1["text"])

    if String.trim(text) == "", do: {:error, :empty}, else: {:ok, text}
  end

  defp handle_response({:ok, %Req.Response{status: status}}), do: {:error, {:http, status}}
  defp handle_response({:error, %Req.TransportError{reason: :timeout}}), do: {:error, :timeout}
  defp handle_response({:error, error}), do: {:error, error}
end
