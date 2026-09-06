defmodule SgAdmin.Groups.GroupTypeTest do
  @moduledoc """
  Covers admin-only CRUD on `GroupType` and the per-organization uniqueness
  of its `name`.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{GroupType, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp regular_actor do
    Ash.Seed.seed!(User, %{email: "regular-#{System.unique_integer()}@example.com"})
  end

  defp create_organization!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
    |> Ash.create!()
  end

  defp create_group_type!(actor, name, org_id) do
    GroupType
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org_id}, actor: actor)
    |> Ash.create!()
  end

  test "an admin can create, update, and destroy a group type scoped to an organization" do
    admin = admin_actor()
    org = create_organization!(admin)

    group_type = create_group_type!(admin, "Red", org.id)
    assert group_type.organization_id == org.id

    updated =
      group_type
      |> Ash.Changeset.for_update(:update, %{name: "Red actualizada"}, actor: admin)
      |> Ash.update!()

    assert updated.name == "Red actualizada"

    assert :ok = Ash.destroy(updated, actor: admin)
  end

  test "a non-admin actor can read but not create/update/destroy" do
    admin = admin_actor()
    reader = regular_actor()
    org = create_organization!(admin)
    group_type = create_group_type!(admin, "Red", org.id)

    assert {:ok, _} = Ash.get(GroupType, group_type.id, actor: reader)

    assert {:error, %Ash.Error.Forbidden{}} =
             GroupType
             |> Ash.Changeset.for_create(
               :create,
               %{name: "Zona", organization_id: org.id},
               actor: reader
             )
             |> Ash.create()

    assert {:error, %Ash.Error.Forbidden{}} =
             group_type
             |> Ash.Changeset.for_update(:update, %{name: "Hackeado"}, actor: reader)
             |> Ash.update()

    assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(group_type, actor: reader)
  end

  test "group type names must be unique per organization" do
    admin = admin_actor()
    org = create_organization!(admin)
    create_group_type!(admin, "Red", org.id)

    assert {:error, %Ash.Error.Invalid{}} =
             GroupType
             |> Ash.Changeset.for_create(
               :create,
               %{name: "Red", organization_id: org.id},
               actor: admin
             )
             |> Ash.create()
  end

  test "the same name is allowed across different organizations" do
    admin = admin_actor()
    org1 = create_organization!(admin)
    org2 = create_organization!(admin)

    create_group_type!(admin, "Red", org1.id)

    assert %GroupType{} = create_group_type!(admin, "Red", org2.id)
  end
end
