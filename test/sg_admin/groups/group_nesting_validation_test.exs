defmodule SgAdmin.Groups.GroupNestingValidationTest do
  @moduledoc """
  Covers `SgAdmin.Groups.Validations.GroupTypeAllowedUnderParent`: root groups
  (no `parent_id`) are unconstrained, while child groups must match an
  explicit `GroupTypeNesting` rule for `{parent.group_type_id,
  group_type_id}` — including the self-nesting case — enforced on both
  `:create` and `:update`.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, GroupType, GroupTypeNesting, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp create_organization!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
    |> Ash.create!()
  end

  defp create_group_type!(actor, name, org_id, opts \\ []) do
    attrs =
      %{name: name, organization_id: org_id}
      |> Map.merge(Map.new(opts))

    GroupType
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  defp allow_nesting!(actor, parent_type_id, child_type_id) do
    GroupTypeNesting
    |> Ash.Changeset.for_create(
      :create,
      %{parent_type_id: parent_type_id, child_type_id: child_type_id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp create_group!(actor, attrs) do
    Group
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  test "a root group is accepted when its type allows allow_root?" do
    admin = admin_actor()
    org = create_organization!(admin)
    parent_network = create_group_type!(admin, "Red", org.id, allow_root?: true)

    assert %Group{} =
             create_group!(admin, %{
               name: "Red Norte",
               group_type_id: parent_network.id,
               organization_id: org.id,
               parent_id: nil
             })
  end

  test "a root group is rejected when its type does not allow allow_root?" do
    admin = admin_actor()
    org = create_organization!(admin)
    zone = create_group_type!(admin, "Zona", org.id)

    assert {:error, %Ash.Error.Invalid{}} =
             Group
             |> Ash.Changeset.for_create(
               :create,
               %{
                 name: "Zona Suelta",
                 group_type_id: zone.id,
                 organization_id: org.id,
                 parent_id: nil
               },
               actor: admin
             )
             |> Ash.create()
  end

  test "a child group is rejected when no nesting rule allows its type under the parent's type" do
    admin = admin_actor()
    org = create_organization!(admin)
    parent_network = create_group_type!(admin, "Red", org.id, allow_root?: true)
    zone = create_group_type!(admin, "Zona", org.id)

    network =
      create_group!(admin, %{
        name: "Red Norte",
        group_type_id: parent_network.id,
        organization_id: org.id,
        parent_id: nil
      })

    assert {:error, %Ash.Error.Invalid{}} =
             Group
             |> Ash.Changeset.for_create(
               :create,
               %{
                 name: "Zona 1",
                 group_type_id: zone.id,
                 organization_id: org.id,
                 parent_id: network.id
               },
               actor: admin
             )
             |> Ash.create()
  end

  test "a child group is accepted once a matching nesting rule exists" do
    admin = admin_actor()
    org = create_organization!(admin)
    parent_network = create_group_type!(admin, "Red", org.id, allow_root?: true)
    zone = create_group_type!(admin, "Zona", org.id)
    allow_nesting!(admin, parent_network.id, zone.id)

    network =
      create_group!(admin, %{
        name: "Red Norte",
        group_type_id: parent_network.id,
        organization_id: org.id,
        parent_id: nil
      })

    assert %Group{} =
             create_group!(admin, %{
               name: "Zona 1",
               group_type_id: zone.id,
               organization_id: org.id,
               parent_id: network.id
             })
  end

  test "a type can nest under itself when the admin allows it" do
    admin = admin_actor()
    org = create_organization!(admin)
    zone = create_group_type!(admin, "Zona", org.id, allow_root?: true)
    allow_nesting!(admin, zone.id, zone.id)

    parent_zone =
      create_group!(admin, %{
        name: "Zona Padre",
        group_type_id: zone.id,
        organization_id: org.id,
        parent_id: nil
      })

    assert %Group{} =
             create_group!(admin, %{
               name: "Zona Hija",
               group_type_id: zone.id,
               organization_id: org.id,
               parent_id: parent_zone.id
             })
  end

  test "updating a group's parent or type re-validates the nesting rule" do
    admin = admin_actor()
    org = create_organization!(admin)
    parent_network = create_group_type!(admin, "Red", org.id, allow_root?: true)
    zone = create_group_type!(admin, "Zona", org.id)
    ministry = create_group_type!(admin, "Ministerio", org.id, allow_root?: true)
    allow_nesting!(admin, parent_network.id, zone.id)

    network =
      create_group!(admin, %{
        name: "Red Norte",
        group_type_id: parent_network.id,
        organization_id: org.id,
        parent_id: nil
      })

    standalone =
      create_group!(admin, %{
        name: "Ministerio de Alabanza",
        group_type_id: ministry.id,
        organization_id: org.id,
        parent_id: nil
      })

    assert {:error, %Ash.Error.Invalid{}} =
             standalone
             |> Ash.Changeset.for_update(:update, %{parent_id: network.id}, actor: admin)
             |> Ash.update()

    zone_group =
      create_group!(admin, %{
        name: "Zona 1",
        group_type_id: zone.id,
        organization_id: org.id,
        parent_id: network.id
      })

    assert {:error, %Ash.Error.Invalid{}} =
             zone_group
             |> Ash.Changeset.for_update(:update, %{group_type_id: ministry.id}, actor: admin)
             |> Ash.update()
  end
end
