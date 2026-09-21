defmodule SgAdmin.Groups.GroupSignupTokenTest do
  @moduledoc """
  Enlace de alta pública (`design_handoff_asistencia` ETAPA_9.md §5e):
  `rotate_signup_token`/`clear_signup_token` fall under the same policy as
  any other `Group` update (`ActorManagesGroupRecursively` + admin bypass)
  — no dedicated policy needed.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Group, GroupType, Membership, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp actor_with_profile!(name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})
    {user, profile}
  end

  defp setup! do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Test Org"}, actor: admin)
      |> Ash.create!()

    type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Grupo", organization_id: org.id, allow_root?: true},
        actor: admin
      )
      |> Ash.create!()

    group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Los Olivos", organization_id: org.id, group_type_id: type.id},
        actor: admin
      )
      |> Ash.create!()

    {leader_user, leader_profile} = actor_with_profile!("Leader")

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, profile_id: leader_profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    {_outsider_user, _outsider_profile} = outsider = actor_with_profile!("Outsider")

    %{group: group, leader_user: leader_user, outsider_user: elem(outsider, 0)}
  end

  test "a leader can generate a signup token for their own group" do
    %{group: group, leader_user: leader_user} = setup!()

    assert {:ok, updated} = Groups.rotate_group_signup_token(group, actor: leader_user)
    assert is_binary(updated.public_signup_token)
    assert updated.public_signup_token != ""
  end

  test "rotating again replaces the token, invalidating the old one" do
    %{group: group, leader_user: leader_user} = setup!()

    {:ok, first} = Groups.rotate_group_signup_token(group, actor: leader_user)
    {:ok, second} = Groups.rotate_group_signup_token(first, actor: leader_user)

    assert first.public_signup_token != second.public_signup_token
  end

  test "clearing the token deactivates the link" do
    %{group: group, leader_user: leader_user} = setup!()

    {:ok, group} = Groups.rotate_group_signup_token(group, actor: leader_user)
    assert {:ok, cleared} = Groups.clear_group_signup_token(group, actor: leader_user)
    assert cleared.public_signup_token == nil
  end

  test "a leader outside the group's subtree cannot rotate its token" do
    %{group: group, outsider_user: outsider_user} = setup!()

    assert {:error, %Ash.Error.Forbidden{}} =
             Groups.rotate_group_signup_token(group, actor: outsider_user)
  end
end
