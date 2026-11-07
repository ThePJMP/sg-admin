defmodule SgAdmin.LocalDateTest do
  use ExUnit.Case, async: true

  alias SgAdmin.LocalDate

  test "from_utc/1 gives the previous local day for the evening hours (UTC-5)" do
    assert LocalDate.from_utc(~U[2026-11-08 02:00:00Z]) == ~D[2026-11-07]
    assert LocalDate.from_utc(~U[2026-11-08 05:00:00Z]) == ~D[2026-11-08]
  end

  test "to_local/1 shifts the wall-clock hour" do
    assert LocalDate.to_local(~U[2026-11-08 02:30:00Z]).hour == 21
  end
end
