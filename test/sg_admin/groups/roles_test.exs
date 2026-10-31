defmodule SgAdmin.Groups.RolesTest do
  use ExUnit.Case, async: true

  alias SgAdmin.Groups.Roles

  defp m(name, role, responsible?),
    do: %{role: role, responsible?: responsible?, profile: %{name: name}}

  test "leader_names/1 lists every leader, responsible first, ignoring members" do
    memberships = [
      m("Zoe", :leader, false),
      m("Carlos", :member, false),
      m("Beto", :leader, true),
      m("Ana", :leader, false)
    ]

    assert Roles.leader_names(memberships) == "Beto, Ana, Zoe"
  end

  test "leader_names/1 is nil without leaders" do
    assert Roles.leader_names([m("Carlos", :member, false)]) == nil
  end
end
