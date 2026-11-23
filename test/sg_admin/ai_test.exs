defmodule SgAdmin.AITest do
  @moduledoc """
  `SgAdmin.AI.enabled?/0` (`docs/PLAN_MENSAJE_SUGERIDO_IA.md` T3): sin llave la
  función de mensaje sugerido no aparece. Cambia config global, así que no es async.
  """
  use ExUnit.Case, async: false

  setup do
    original = Application.get_env(:sg_admin, SgAdmin.AI)
    on_exit(fn -> Application.put_env(:sg_admin, SgAdmin.AI, original) end)
    %{original: original}
  end

  test "disabled without an api key", %{original: original} do
    Application.put_env(:sg_admin, SgAdmin.AI, Keyword.put(original, :api_key, nil))
    refute SgAdmin.AI.enabled?()
  end

  test "disabled with a blank api key", %{original: original} do
    Application.put_env(:sg_admin, SgAdmin.AI, Keyword.put(original, :api_key, "  "))
    refute SgAdmin.AI.enabled?()
  end

  test "enabled with an api key", %{original: original} do
    Application.put_env(:sg_admin, SgAdmin.AI, Keyword.put(original, :api_key, "sk-test"))
    assert SgAdmin.AI.enabled?()
  end
end
