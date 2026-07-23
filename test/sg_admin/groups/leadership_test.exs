defmodule SgAdmin.Groups.LeadershipTest do
  @moduledoc """
  Covers Membership-based leadership at any Group level: assigning leaders
  with various roles, loading them back through `leaders`, the unique
  profile/group constraint, and the admin-only write policy.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, Membership, Organization}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp regular_actor do
    Ash.Seed.seed!(User, %{email: "regular-#{System.unique_integer()}@example.com"})
  end

  defp profile!(name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})
  end

  defp create_organization!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
    |> Ash.create!()
  end

  defp create_group!(actor, type, name, parent_id: parent_id, organization_id: org_id) do
    Group
    |> Ash.Changeset.for_create(:create, %{type: type, name: name, parent_id: parent_id, organization_id: org_id}, actor: actor)
    |> Ash.create!()
  end

  test "assigns up to 2 leaders to a group and loads them back via :leaders" do
    actor = admin_actor()
    org = create_organization!(actor)
    group = create_group!(actor, :small_group, "Grupo A", parent_id: nil, organization_id: org.id)
    leader1 = profile!("Lider 1")
    leader2 = profile!("Lider 2")

    for leader <- [leader1, leader2] do
      Membership
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, profile_id: leader.id, role: :leader},
        actor: actor
      )
      |> Ash.create!()
    end

    loaded = Ash.load!(group, [:leaders], actor: actor)
    leader_ids = Enum.map(loaded.leaders, & &1.id) |> Enum.sort()
    assert leader_ids == Enum.sort([leader1.id, leader2.id])
  end

  test "the same profile cannot be assigned twice to the same group" do
    actor = admin_actor()
    org = create_organization!(actor)
    group = create_group!(actor, :small_group, "Grupo B", parent_id: nil, organization_id: org.id)
    leader = profile!("Lider Duplicado")

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, profile_id: leader.id, role: :leader},
      actor: actor
    )
    |> Ash.create!()

    assert {:error, %Ash.Error.Invalid{}} =
             Membership
             |> Ash.Changeset.for_create(
               :create,
               %{group_id: group.id, profile_id: leader.id, role: :leader},
               actor: actor
             )
             |> Ash.create()
  end

  test "a non-admin actor cannot assign a group leader" do
    actor = admin_actor()
    non_admin = regular_actor()
    org = create_organization!(actor)
    group = create_group!(actor, :small_group, "Grupo C", parent_id: nil, organization_id: org.id)
    leader = profile!("Lider")

    assert {:error, %Ash.Error.Forbidden{}} =
             Membership
             |> Ash.Changeset.for_create(
               :create,
               %{group_id: group.id, profile_id: leader.id, role: :leader},
               actor: non_admin
             )
             |> Ash.create()
  end
end
