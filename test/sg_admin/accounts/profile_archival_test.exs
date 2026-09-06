defmodule SgAdmin.Accounts.ProfileArchivalTest do
  @moduledoc """
  Persona ↔ Usuario, §4 / `design_handoff_admin/PLAN.md` Etapa 2c: archiving
  a `Profile` with a linked `User` suspends that user's access and revokes
  every outstanding token; unarchiving restores it. A profile with no user
  archives with no side effect.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts
  alias SgAdmin.Accounts.{Profile, Token, User}

  defp admin do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp leader_with_token! do
    user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Líder", user_id: user.id})
    {:ok, token, _claims} = AshAuthentication.Jwt.token_for_user(user)
    {user, profile, token}
  end

  defp archive!(profile, actor) do
    profile
    |> Ash.Changeset.for_destroy(:destroy, %{}, actor: actor)
    |> Ash.destroy!()
  end

  defp revoked?(token) do
    Token
    |> Ash.ActionInput.for_action(:revoked?, %{token: token})
    |> Ash.run_action!(authorize?: false)
  end

  test "archiving a profile with a linked user suspends it and revokes their tokens" do
    admin = admin()
    {user, profile, token} = leader_with_token!()

    refute revoked?(token)

    archive!(profile, admin)

    reloaded_user = Ash.get!(User, user.id, actor: admin, authorize?: false)
    assert reloaded_user.suspended?
    assert revoked?(token)
  end

  test "archiving a profile with no linked user is a no-op for access" do
    admin = admin()

    profile =
      Profile
      |> Ash.Changeset.for_create(
        :create_roster_member,
        %{first_name: "Solo", paternal_last_name: "Roster"},
        actor: admin
      )
      |> Ash.create!()

    archive!(profile, admin)
    assert Ash.get!(Profile, profile.id, actor: admin, not_found_error?: false) == nil
  end

  test "unarchiving a profile restores the linked user's access" do
    admin = admin()
    {user, profile, _token} = leader_with_token!()

    archive!(profile, admin)
    assert Ash.get!(User, user.id, actor: admin, authorize?: false).suspended?

    archived =
      Profile
      |> Ash.Query.for_read(:archived, %{}, actor: admin)
      |> Ash.Query.filter(id == ^profile.id)
      |> Ash.read_one!()

    assert {:ok, _} = Accounts.unarchive_profile(archived, actor: admin)
    refute Ash.get!(User, user.id, actor: admin, authorize?: false).suspended?
  end

  test "an archived profile's user_id is free to reuse" do
    admin = admin()
    {user, profile, _token} = leader_with_token!()

    archive!(profile, admin)

    # same user_id, different profile — allowed now that the first is archived
    second =
      Profile
      |> Ash.Changeset.for_create(
        :create,
        %{first_name: "Nueva", paternal_last_name: "Ficha", user_id: user.id},
        actor: admin
      )
      |> Ash.create!()

    assert second.user_id == user.id
  end
end
