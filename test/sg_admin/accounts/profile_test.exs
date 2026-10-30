defmodule SgAdmin.Accounts.ProfileTest do
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}

  defp create_user(email, opts \\ []) do
    Ash.Seed.seed!(User, %{email: email, admin: opts[:admin] == true})
  end

  test "a user can create their own profile, and :name is composed from the split name fields" do
    user = create_user("owner@example.com")

    assert {:ok, profile} =
             Profile
             |> Ash.Changeset.for_create(
               :create,
               %{first_name: "Owner", paternal_last_name: "Uno", user_id: user.id},
               actor: user
             )
             |> Ash.create()

    assert profile.name == "Owner Uno"
    assert Ash.load!(profile, :admin).admin == false
  end

  test "missing name parts are reported per-field, not as a combined error" do
    user = create_user("nameless@example.com")

    assert {:error, %Ash.Error.Invalid{} = error} =
             Profile
             |> Ash.Changeset.for_create(:create, %{first_name: "Solo", user_id: user.id},
               actor: user
             )
             |> Ash.create()

    assert [%{field: :paternal_last_name, message: "es obligatorio"}] =
             Enum.filter(error.errors, &match?(%{field: :paternal_last_name}, &1))
  end

  test "a user cannot create a profile for someone else" do
    owner = create_user("real-owner@example.com")
    intruder = create_user("intruder@example.com")

    assert {:error, %Ash.Error.Forbidden{}} =
             Profile
             |> Ash.Changeset.for_create(
               :create,
               %{first_name: "Fake", paternal_last_name: "Person", user_id: owner.id},
               actor: intruder
             )
             |> Ash.create()
  end

  test "a user can only have one profile" do
    user = create_user("single-profile@example.com")

    assert {:ok, _profile} =
             Profile
             |> Ash.Changeset.for_create(
               :create,
               %{first_name: "First", paternal_last_name: "Profile", user_id: user.id},
               actor: user
             )
             |> Ash.create()

    assert {:error, _} =
             Profile
             |> Ash.Changeset.for_create(
               :create,
               %{first_name: "Second", paternal_last_name: "Profile", user_id: user.id},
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
             |> Ash.Changeset.for_update(
               :update,
               %{first_name: "Hijacked", paternal_last_name: "Profile"},
               actor: intruder
             )
             |> Ash.update()
  end

  test "any authenticated actor can create a roster-only profile with no user" do
    actor = create_user("leader@example.com")

    assert {:ok, profile} =
             Profile
             |> Ash.Changeset.for_create(
               :create_roster_member,
               %{first_name: "Roster", paternal_last_name: "Only", phone: "555-1234"},
               actor: actor
             )
             |> Ash.create()

    assert profile.name == "Roster Only"
    # Normalizado a E.164 (`Changes.NormalizePhone`, ETAPA_9.md §3/9b) con el
    # `default_country_code` de la organización por defecto.
    # El creador no lidera a la persona recién creada: no ve su teléfono.
    assert Ash.get!(Profile, profile.id, authorize?: false).phone == "+525551234"
    assert profile.user_id == nil
  end

  test "create_roster_member does not accept user_id as input" do
    actor = create_user("leader2@example.com")
    other_user = create_user("other-user@example.com")

    assert {:error, %Ash.Error.Invalid{}} =
             Profile
             |> Ash.Changeset.for_create(
               :create_roster_member,
               %{first_name: "Sneaky", user_id: other_user.id},
               actor: actor
             )
             |> Ash.create()
  end

  test "multiple roster-only profiles (nil user_id) can coexist" do
    actor = create_user("leader3@example.com")

    assert {:ok, _} =
             Profile
             |> Ash.Changeset.for_create(:create_roster_member, %{first_name: "Person A"},
               actor: actor
             )
             |> Ash.create()

    assert {:ok, _} =
             Profile
             |> Ash.Changeset.for_create(:create_roster_member, %{first_name: "Person B"},
               actor: actor
             )
             |> Ash.create()
  end

  test "an admin can update any profile's contact info" do
    admin_user = create_user("admin2@example.com", admin: true)

    other_user = create_user("other2@example.com")
    profile = Ash.Seed.seed!(Profile, %{name: "Other", user_id: other_user.id})

    assert {:ok, updated} =
             profile
             |> Ash.Changeset.for_update(
               :update,
               %{first_name: "Renamed", paternal_last_name: "Person"},
               actor: admin_user
             )
             |> Ash.update()

    assert updated.name == "Renamed Person"
  end

  test "an admin can grant the admin flag on a User; a non-admin cannot" do
    admin_user = create_user("granter@example.com", admin: true)
    target = create_user("target@example.com")

    assert {:ok, updated} =
             target
             |> Ash.Changeset.for_update(:set_admin, %{admin: true}, actor: admin_user)
             |> Ash.update()

    assert updated.admin == true

    assert {:error, %Ash.Error.Forbidden{}} =
             create_user("self-promote@example.com")
             |> Ash.Changeset.for_update(:set_admin, %{admin: true},
               actor: create_user("nope@example.com")
             )
             |> Ash.update()
  end
end
