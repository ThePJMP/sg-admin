defmodule SgAdmin.AI.AnthropicTest do
  @moduledoc """
  Cliente HTTP de la API de Mensajes de Anthropic (`docs/PLAN_MENSAJE_SUGERIDO_IA.md`
  §2.1, T2). Sin red: `Req.Test` responde en lugar de api.anthropic.com.
  """
  use ExUnit.Case, async: true

  alias SgAdmin.AI.Anthropic

  @opts [
    api_key: "sk-test",
    model: "claude-sonnet-5-5",
    req_options: [plug: {Req.Test, Anthropic}]
  ]

  defp text_response(conn, text),
    do: Req.Test.json(conn, %{"content" => [%{"type" => "text", "text" => text}]})

  test "posts system + user to /v1/messages with the right headers and model" do
    test_pid = self()

    Req.Test.stub(Anthropic, fn conn ->
      {:ok, body, conn} = Plug.Conn.read_body(conn)
      send(test_pid, {:request, conn, Jason.decode!(body)})
      text_response(conn, "Hola")
    end)

    assert {:ok, "Hola"} = Anthropic.complete("Eres amable.", "Escribe a Ana.", @opts)

    assert_received {:request, conn, body}
    assert conn.method == "POST"
    assert conn.request_path == "/v1/messages"
    assert Plug.Conn.get_req_header(conn, "x-api-key") == ["sk-test"]
    assert Plug.Conn.get_req_header(conn, "anthropic-version") == ["2023-06-01"]

    assert body["model"] == "claude-sonnet-5-5"
    assert body["system"] == "Eres amable."
    assert body["messages"] == [%{"role" => "user", "content" => "Escribe a Ana."}]
    assert is_integer(body["max_tokens"]) and body["max_tokens"] <= 400
  end

  test "joins several text blocks of the answer" do
    Req.Test.stub(Anthropic, fn conn ->
      Req.Test.json(conn, %{
        "content" => [
          %{"type" => "text", "text" => "Hola "},
          %{"type" => "text", "text" => "Ana"}
        ]
      })
    end)

    assert {:ok, "Hola Ana"} = Anthropic.complete("s", "u", @opts)
  end

  test "an HTTP error becomes {:error, {:http, status}}" do
    Req.Test.stub(Anthropic, fn conn ->
      conn |> Plug.Conn.put_status(529) |> Req.Test.json(%{"type" => "error"})
    end)

    assert {:error, {:http, 529}} = Anthropic.complete("s", "u", @opts)
  end

  test "a timeout becomes {:error, :timeout} without retrying" do
    test_pid = self()

    Req.Test.stub(Anthropic, fn conn ->
      send(test_pid, :attempt)
      Req.Test.transport_error(conn, :timeout)
    end)

    assert {:error, :timeout} = Anthropic.complete("s", "u", @opts)
    assert_received :attempt
    refute_received :attempt
  end

  test "an answer without text is an error" do
    Req.Test.stub(Anthropic, fn conn -> Req.Test.json(conn, %{"content" => []}) end)

    assert {:error, :empty} = Anthropic.complete("s", "u", @opts)
  end

  test "without an api key it does not call out" do
    Req.Test.stub(Anthropic, fn _conn -> flunk("no debía llamar a la API") end)

    assert {:error, :disabled} =
             Anthropic.complete("s", "u", Keyword.put(@opts, :api_key, nil))
  end
end
