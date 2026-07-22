defmodule SgAdmin.Accounts.ProfileTest do
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}

  defp create_user(email) do
    Ash.Seed.seed!(User, %{email: email})
  end

  test "a user can create their own profile" do
    user = create_user("owner@example.com")

    assert {:ok, profile} =
             Profile
             |> Ash.Changeset.for_create(:create, %{name: "Owner", user_id: user.id}, actor: user)
             |> Ash.create()

    assert profile.name == "Owner"
    assert profile.admin == false
  end

  test "a user cannot create a profile for someone else" do
    owner = create_user("real-owner@example.com")
    intruder = create_user("intruder@example.com")

    assert {:error, %Ash.Error.Forbidden{}} =
             Profile
             |> Ash.Changeset.for_create(:create, %{name: "Fake", user_id: owner.id},
               actor: intruder
             )
             |> Ash.create()
  end

  test "a user can only have one profile" do
    user = create_user("single-profile@example.com")

    assert {:ok, _profile} =
             Profile
             |> Ash.Changeset.for_create(:create, %{name: "First", user_id: user.id}, actor: user)
             |> Ash.create()

    assert {:error, _} =
             Profile
             |> Ash.Changeset.for_create(:create, %{name: "Second", user_id: user.id},
               actor: user
             )
             |> Ash.create()
  end
end
