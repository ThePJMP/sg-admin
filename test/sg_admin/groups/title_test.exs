defmodule SgAdmin.Groups.TitleTest do
  @moduledoc """
  Covers admin-only CRUD on `Title`, per-organization name uniqueness, and
  `ProfileTitle` grants — including that the same `Title` can be held by a
  `Profile` at multiple independent scopes (org-wide and per-`Group`), and
  that holding a `Title` is independent of `Membership.role`.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, Membership, Organization, ProfileTitle, Title}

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
    |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
    |> Ash.create!()
  end

  defp create_title!(actor, name, org_id) do
    Title
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org_id}, actor: actor)
    |> Ash.create!()
  end

  defp create_group!(actor, org_id, name) do
    Group
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org_id}, actor: actor)
    |> Ash.create!()
  end

  defp create_profile!(name) do
    user = Ash.Seed.seed!(User, %{email: "profile-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})
  end

  defp grant_title!(actor, profile_id, title_id, scope_group_id) do
    ProfileTitle
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: profile_id, title_id: title_id, scope_group_id: scope_group_id},
      actor: actor
    )
    |> Ash.create!()
  end

  test "an admin can create, update, and destroy a title scoped to an organization" do
    admin = admin_actor()
    org = create_organization!(admin)

    title = create_title!(admin, "Anciano", org.id)
    assert title.organization_id == org.id

    updated =
      title
      |> Ash.Changeset.for_update(:update, %{name: "Anciano actualizado"}, actor: admin)
      |> Ash.update!()

    assert updated.name == "Anciano actualizado"

    assert :ok = Ash.destroy(updated, actor: admin)
  end

  test "a non-admin actor can read but not create/update/destroy titles" do
    admin = admin_actor()
    reader = regular_actor()
    org = create_organization!(admin)
    title = create_title!(admin, "Anciano", org.id)

    assert {:ok, _} = Ash.get(Title, title.id, actor: reader)

    assert {:error, %Ash.Error.Forbidden{}} =
             Title
             |> Ash.Changeset.for_create(
               :create,
               %{name: "Diacono", organization_id: org.id},
               actor: reader
             )
             |> Ash.create()

    assert {:error, %Ash.Error.Forbidden{}} =
             title
             |> Ash.Changeset.for_update(:update, %{name: "Hackeado"}, actor: reader)
             |> Ash.update()

    assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(title, actor: reader)
  end

  test "title names must be unique per organization" do
    admin = admin_actor()
    org = create_organization!(admin)
    create_title!(admin, "Anciano", org.id)

    assert {:error, %Ash.Error.Invalid{}} =
             Title
             |> Ash.Changeset.for_create(
               :create,
               %{name: "Anciano", organization_id: org.id},
               actor: admin
             )
             |> Ash.create()
  end

  test "a profile can hold the same title at multiple independent scopes" do
    admin = admin_actor()
    org = create_organization!(admin)
    title = create_title!(admin, "Anciano", org.id)
    network = create_group!(admin, org.id, "Red Juvenil")
    profile = create_profile!("Juan")

    org_level = grant_title!(admin, profile.id, title.id, nil)
    network_level = grant_title!(admin, profile.id, title.id, network.id)

    assert org_level.scope_group_id == nil
    assert network_level.scope_group_id == network.id
  end

  test "granting the same title at the same scope twice is rejected" do
    admin = admin_actor()
    org = create_organization!(admin)
    title = create_title!(admin, "Anciano", org.id)
    profile = create_profile!("Juan")

    grant_title!(admin, profile.id, title.id, nil)

    assert {:error, %Ash.Error.Invalid{}} =
             ProfileTitle
             |> Ash.Changeset.for_create(
               :create,
               %{profile_id: profile.id, title_id: title.id, scope_group_id: nil},
               actor: admin
             )
             |> Ash.create()
  end

  test "holding a title is independent of a membership role in the same group" do
    admin = admin_actor()
    org = create_organization!(admin)
    title = create_title!(admin, "Anciano", org.id)
    network = create_group!(admin, org.id, "Red Juvenil")
    profile = create_profile!("Juan")

    membership =
      Membership
      |> Ash.Changeset.for_create(
        :create,
        %{profile_id: profile.id, group_id: network.id, role: :leader},
        actor: admin
      )
      |> Ash.create!()

    profile_title = grant_title!(admin, profile.id, title.id, network.id)

    assert membership.role == :leader
    assert profile_title.title_id == title.id
  end
end
