defmodule SgAdmin.AI.ScrubTest do
  @moduledoc """
  Saneador de los textos que sí viajan a la IA (nombre del grupo, título del
  evento, etapa, fuente) — `docs/PLAN_MENSAJE_SUGERIDO_IA.md` §2.2 capa 2, T6b.
  """
  use ExUnit.Case, async: true

  alias SgAdmin.AI.Scrub

  test "removes phone numbers in common formats" do
    for phone <- [
          "9981234567",
          "998 123 4567",
          "998-123-4567",
          "+52 998 123 4567",
          "(998) 123-4567"
        ] do
      assert Scrub.text("Célula #{phone} centro") == "Célula [omitido] centro",
             "no quitó #{inspect(phone)}"
    end
  end

  test "removes emails and urls" do
    assert Scrub.text("Escribe a ana.lopez@gmail.com") == "Escribe a [omitido]"
    assert Scrub.text("Info en https://iglesia.mx/grupos") == "Info en [omitido]"
    assert Scrub.text("Info en www.iglesia.mx") == "Info en [omitido]"
  end

  test "leaves ordinary text, short numbers and times alone" do
    assert Scrub.text("Jóvenes Zona 3 · jueves 19:00") == "Jóvenes Zona 3 · jueves 19:00"
    assert Scrub.text("Retiro 2026") == "Retiro 2026"
  end

  test "nil stays nil" do
    assert Scrub.text(nil) == nil
  end
end
