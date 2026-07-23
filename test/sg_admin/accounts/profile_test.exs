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

  test "a user cannot update someone else's profile" do
    owner = create_user("owner2@example.com")
    intruder = create_user("intruder2@example.com")

    profile = Ash.Seed.seed!(Profile, %{name: "Owner", user_id: owner.id})

    assert {:error, %Ash.Error.Forbidden{}} =
             profile
             |> Ash.Changeset.for_update(:update, %{name: "Hijacked"}, actor: intruder)
             |> Ash.update()
  end

  test "any authenticated actor can create a roster-only profile with no user" do
    actor = create_user("leader@example.com")

    assert {:ok, profile} =
             Profile
             |> Ash.Changeset.for_create(:create_roster_member, %{name: "Roster Only", phone: "555-1234"},
               actor: actor
             )
             |> Ash.create()

    assert profile.name == "Roster Only"
    assert profile.phone == "555-1234"
    assert profile.user_id == nil
  end

  test "create_roster_member does not accept user_id as input" do
    actor = create_user("leader2@example.com")
    other_user = create_user("other-user@example.com")

    assert {:error, %Ash.Error.Invalid{}} =
             Profile
             |> Ash.Changeset.for_create(
               :create_roster_member,
               %{name: "Sneaky", user_id: other_user.id},
               actor: actor
             )
             |> Ash.create()
  end

  test "multiple roster-only profiles (nil user_id) can coexist" do
    actor = create_user("leader3@example.com")

    assert {:ok, _} =
             Profile
             |> Ash.Changeset.for_create(:create_roster_member, %{name: "Person A"}, actor: actor)
             |> Ash.create()

    assert {:ok, _} =
             Profile
             |> Ash.Changeset.for_create(:create_roster_member, %{name: "Person B"}, actor: actor)
             |> Ash.create()
  end

  test "an admin can update any profile" do
    admin_user = create_user("admin2@example.com")
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: admin_user.id})

    other_user = create_user("other2@example.com")
    profile = Ash.Seed.seed!(Profile, %{name: "Other", user_id: other_user.id})

    assert {:ok, updated} =
             profile
             |> Ash.Changeset.for_update(:update, %{name: "Renamed", admin: true},
               actor: admin_user
             )
             |> Ash.update()

    assert updated.name == "Renamed"
    assert updated.admin == true
  end
end
