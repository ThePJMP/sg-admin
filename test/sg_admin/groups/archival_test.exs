defmodule SgAdmin.Groups.ArchivalTest do
  @moduledoc """
  Covers the cross-cutting soft-archive on the structure resources
  (`design_handoff_admin/PLAN.md` Etapa 2): `:destroy` archives instead of
  deleting, the default read hides archived rows, `:all_including_archived`
  shows them, archived names free up, `unarchive` brings a row back and
  `delete_permanently` really deletes.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{GroupType, Organization, Title}

  defp admin do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp org!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
    |> Ash.create!()
  end

  test "destroying a group type archives it and hides it from the default read" do
    actor = admin()
    org = org!(actor)

    type = Groups.create_group_type!(%{name: "Célula", organization_id: org.id}, actor: actor)

    assert :ok = Groups.destroy_group_type(type, actor: actor)

    assert Groups.get_group_type!(type.id, actor: actor, not_found_error?: false) == nil

    reloaded =
      GroupType
      |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
      |> Ash.read_one!()

    assert reloaded.id == type.id
    assert reloaded.archived_at
  end

  test "an archived name is free to reuse, and unarchiving brings the row back" do
    actor = admin()
    org = org!(actor)

    first = Groups.create_group_type!(%{name: "Zona", organization_id: org.id}, actor: actor)
    :ok = Groups.destroy_group_type(first, actor: actor)

    # same name, same org — allowed now that `first` is archived
    second = Groups.create_group_type!(%{name: "Zona", organization_id: org.id}, actor: actor)
    assert second.id != first.id

    # unarchive the first: two live "Zona" would now collide
    archived =
      GroupType
      |> Ash.Query.for_read(:archived, %{}, actor: actor)
      |> Ash.read_one!()

    assert {:error, _} = Groups.unarchive_group_type(archived, actor: actor)

    :ok = Groups.destroy_group_type(second, actor: actor)
    assert {:ok, revived} = Groups.unarchive_group_type(archived, actor: actor)
    assert is_nil(revived.archived_at)
  end

  test "delete_permanently really removes the row" do
    actor = admin()
    org = org!(actor)
    title = Groups.create_title!(%{name: "Anciano", organization_id: org.id}, actor: actor)

    assert :ok = Groups.delete_title_permanently(title, actor: actor)

    assert Title
           |> Ash.Query.for_read(:all_including_archived, %{}, actor: actor)
           |> Ash.read!()
           |> Enum.filter(&(&1.id == title.id)) == []
  end
end
