defmodule SgAdminWeb.HomeComponentsTest do
  use ExUnit.Case, async: true

  import Phoenix.LiveViewTest

  alias SgAdminWeb.HomeComponents

  defp task(n), do: %{id: "t#{n}", body: "Tarea #{n}", due_on: nil}

  test "pending_tasks_card shows 3 tasks and folds the rest behind «Ver N más»" do
    html =
      render_component(&HomeComponents.pending_tasks_card/1, tasks: Enum.map(1..5, &task/1))

    assert html =~ "Pendientes · 5"
    assert html =~ "Ver 2 más"
    # the folded ones are still in the page, inside <details>
    [_, folded] = String.split(html, "<details", parts: 2)
    assert folded =~ "Tarea 4"
    assert folded =~ "Tarea 5"
    refute folded =~ "Tarea 3"
  end

  test "pending_tasks_card has no fold when there are 3 or fewer" do
    html = render_component(&HomeComponents.pending_tasks_card/1, tasks: Enum.map(1..3, &task/1))

    refute html =~ "Ver "
    refute html =~ "<details"
  end

  test "attendance_cta renders a big link only when there is a path" do
    html = render_component(&HomeComponents.attendance_cta/1, path: "/groups/1/attendance")
    assert html =~ ~s(href="/groups/1/attendance")
    assert html =~ "Pasar lista de esta semana"

    assert render_component(&HomeComponents.attendance_cta/1, path: nil) |> String.trim() == ""
  end
end
