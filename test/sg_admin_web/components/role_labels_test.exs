defmodule SgAdminWeb.RoleLabelsTest do
  use ExUnit.Case, async: true

  alias SgAdminWeb.RoleLabels

  @settings %{member_label: nil, leader_label: "Mentor", coordinator_label: ""}

  test "a membership's own label wins over the group type's role name" do
    assert RoleLabels.membership_label(@settings, %{role: :leader, label: "Sublíder"}) ==
             "Sublíder"
  end

  test "without a label it falls back to the group type's name for the role" do
    assert RoleLabels.membership_label(@settings, %{role: :leader, label: nil}) == "Mentor"
    assert RoleLabels.membership_label(@settings, %{role: :leader, label: ""}) == "Mentor"
  end

  test "without a label or a type override it falls back to the generic name" do
    assert RoleLabels.membership_label(@settings, %{role: :member, label: nil}) == "Miembro"
    assert RoleLabels.membership_label(nil, %{role: :coordinator, label: nil}) == "Coordinador"
  end
end
