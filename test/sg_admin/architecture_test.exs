defmodule SgAdmin.ArchitectureTest do
  use ExUnit.Case, async: true

  # Domain code must not depend on the web layer. Allowed: the application
  # supervisor (starts the endpoint) and the two emails, which build links
  # with `verified_routes`.
  @allowed ~w(
    lib/sg_admin/application.ex
    lib/sg_admin/accounts/user/senders/send_magic_link_email.ex
    lib/sg_admin/follow_up/task_digest_email.ex
  )

  test "SgAdmin.* does not reference SgAdminWeb.* outside the allowlist" do
    offenders =
      "lib/sg_admin/**/*.ex"
      |> Path.wildcard()
      |> Enum.reject(&(&1 in @allowed))
      |> Enum.filter(&references_web?/1)

    assert offenders == []
  end

  # AST walk, so mentions in comments and docs don't count.
  defp references_web?(path) do
    {:ok, ast} = path |> File.read!() |> Code.string_to_quoted()

    {_, found?} =
      Macro.prewalk(ast, false, fn
        {:__aliases__, _, [:SgAdminWeb | _]} = node, _ -> {node, true}
        node, acc -> {node, acc}
      end)

    found?
  end
end
