defmodule SgAdmin.DefaultCountryCodeTest do
  @moduledoc """
  Phone normalization no longer looks organizations up from Accounts: the
  caller passes the prefix (`Groups.default_country_code/1`) as an argument.
  """
  use SgAdmin.DataCase, async: true

  import SgAdmin.GroupFixtures

  alias SgAdmin.{Accounts, Groups}
  alias SgAdmin.Groups.PublicSignup

  defp org_with_code!(admin, code) do
    org = create_organization!(admin)
    Groups.update_organization!(org, %{default_country_code: code}, actor: admin)
  end

  describe "Groups.default_country_code/1" do
    test "is the prefix of the group's organization" do
      admin = admin_actor()
      org = org_with_code!(admin, "+57")
      group = create_group!(admin, org.id, "Grupo")

      assert Groups.default_country_code(group.id) == "+57"
    end

    test "falls back to +52 for an unknown group" do
      assert Groups.default_country_code(Ash.UUID.generate()) == "+52"
    end
  end

  describe "NormalizePhone" do
    test "prepends the argument instead of a hardcoded prefix" do
      admin = admin_actor()

      profile =
        Accounts.create_roster_member!(
          %{first_name: "Ana", phone: "(300) 123-4567", default_country_code: "+57"},
          actor: admin
        )

      assert profile.phone == "+573001234567"
    end

    test "defaults to +52 and leaves numbers that already carry a prefix alone" do
      admin = admin_actor()

      local =
        Accounts.create_roster_member!(%{first_name: "Bea", phone: "555 1234"}, actor: admin)

      full =
        Accounts.create_roster_member!(%{first_name: "Cris", phone: "+34 600 000 000"},
          actor: admin
        )

      assert local.phone == "+525551234"
      assert full.phone == "+34 600 000 000"
    end
  end

  test "the public signup normalizes with the prefix of the token's organization" do
    admin = admin_actor()
    org = org_with_code!(admin, "+57")
    group = create_group!(admin, org.id, "Grupo")

    {:ok, profile} =
      PublicSignup.register(%{
        first_name: "Visita",
        paternal_last_name: "Nueva",
        phone: "300 123 4567",
        group_id: group.id
      })

    assert profile.phone == "+573001234567"
  end
end
