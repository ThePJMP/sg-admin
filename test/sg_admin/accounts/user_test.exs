defmodule SgAdmin.Accounts.UserTest do
  @moduledoc """
  Characterization tests for the existing User resource, written before
  extending the Accounts domain with Profile/roles, to lock in current
  magic-link authentication behavior.
  """
  use SgAdmin.DataCase, async: true

  alias AshAuthentication.Strategy
  alias AshAuthentication.Strategy.MagicLink
  alias SgAdmin.Accounts.User

  setup do
    strategy = AshAuthentication.Info.strategy!(User, :magic_link)
    %{strategy: strategy}
  end

  test "an uninvited email cannot register via magic link", %{strategy: strategy} do
    email = "newperson@example.com"

    assert {:ok, token} =
             MagicLink.request_token_for(strategy, %User{email: email}, [])

    assert {:error, _} = Strategy.action(strategy, :sign_in, %{"token" => token})
    assert [] = Ash.read!(User, authorize?: false) |> Enum.filter(&(to_string(&1.email) == email))
  end

  test "requesting a link for an uninvited email sends nothing" do
    assert :ok = SgAdmin.Accounts.request_magic_link("stranger@example.com", authorize?: false)
    refute_received {:email, _}

    assert [] =
             Ash.read!(User, authorize?: false)
             |> Enum.filter(&(to_string(&1.email) == "stranger@example.com"))
  end

  test "signs in an existing user via magic link and reuses the same user id", %{
    strategy: strategy
  } do
    email = "existing@example.com"
    user = Ash.Seed.seed!(User, %{email: email})

    {:ok, token} = MagicLink.request_token_for(strategy, user, [])
    assert {:ok, first_user} = Strategy.action(strategy, :sign_in, %{"token" => token})

    {:ok, second_token} = MagicLink.request_token_for(strategy, user, [])
    assert {:ok, second_user} = Strategy.action(strategy, :sign_in, %{"token" => second_token})

    assert first_user.id == second_user.id
    assert first_user.last_signed_in_at
    assert second_user.__metadata__.token
  end

  test "get_by_email finds a user by their email" do
    email = "lookup@example.com"
    user = Ash.Seed.seed!(User, %{email: email})

    found =
      User
      |> Ash.Query.for_read(:get_by_email, %{email: email})
      |> Ash.read_one!(authorize?: false)

    assert found.id == user.id
  end

  test "email is unique across users" do
    email = "duplicate@example.com"
    Ash.Seed.seed!(User, %{email: email})

    assert_raise Ash.Error.Invalid, fn ->
      Ash.Seed.seed!(User, %{email: email})
    end
  end

  test "an admin actor can list users (authorize? true, not just authorize?: false)" do
    admin_user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Admin", user_id: admin_user.id})

    assert {:ok, [_ | _]} = Ash.read(User, actor: admin_user)
  end

  test "admin authority is on the User and needs no linked Profile" do
    # A technical administrator who doesn't congregate (design_handoff_admin §4).
    admin =
      Ash.Seed.seed!(User, %{email: "tech-#{System.unique_integer()}@example.com", admin: true})

    refute Ash.load!(admin, :profile, authorize?: false).profile

    org =
      SgAdmin.Groups.Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    assert org.name == "Iglesia"
  end

  test "set_admin: an admin can grant it, a non-admin cannot" do
    admin =
      Ash.Seed.seed!(User, %{email: "boss-#{System.unique_integer()}@example.com", admin: true})

    target = Ash.Seed.seed!(User, %{email: "t-#{System.unique_integer()}@example.com"})

    assert {:ok, %{admin: true}} =
             target
             |> Ash.Changeset.for_update(:set_admin, %{admin: true}, actor: admin)
             |> Ash.update()

    non_admin = Ash.Seed.seed!(User, %{email: "n-#{System.unique_integer()}@example.com"})

    assert {:error, %Ash.Error.Forbidden{}} =
             target
             |> Ash.Changeset.for_update(:set_admin, %{admin: false}, actor: non_admin)
             |> Ash.update()
  end

  test "Profile.admin mirrors the linked User" do
    user = Ash.Seed.seed!(User, %{email: "u-#{System.unique_integer()}@example.com", admin: true})
    profile = Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Con acceso", user_id: user.id})

    assert Ash.load!(profile, :admin, authorize?: false).admin == true

    orphan = Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Sin usuario"})
    assert Ash.load!(orphan, :admin, authorize?: false).admin == false
  end
end
