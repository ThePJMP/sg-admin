defmodule SgAdminWeb.HomeMetricsComponentsTest do
  use ExUnit.Case, async: true

  alias SgAdminWeb.HomeMetricsComponents

  test "coverage_line stays silent when everyone listed was marked" do
    assert HomeMetricsComponents.coverage_line(%{coverage: {80, 80}, incomplete_groups: 0}) == nil
    assert HomeMetricsComponents.coverage_line(%{}) == nil
  end

  test "coverage_line says how much was marked and how many groups are incomplete" do
    assert HomeMetricsComponents.coverage_line(%{coverage: {62, 80}, incomplete_groups: 3}) ==
             "Marcadas 62 de 80 · 3 grupos incompletos"

    assert HomeMetricsComponents.coverage_line(%{coverage: {62, 80}, incomplete_groups: 0}) ==
             "Marcadas 62 de 80"
  end
end
