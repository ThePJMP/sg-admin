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

  test "registers a new user via magic link sign in", %{strategy: strategy} do
    email = "newperson@example.com"

    assert {:ok, token} =
             MagicLink.request_token_for(strategy, %User{email: email}, [])

    assert {:ok, user} = Strategy.action(strategy, :sign_in, %{"token" => token})
    assert to_string(user.email) == email
  end

  test "signs in an existing user via magic link and reuses the same user id", %{
    strategy: strategy
  } do
    email = "existing@example.com"

    {:ok, token} = MagicLink.request_token_for(strategy, %User{email: email}, [])
    assert {:ok, first_user} = Strategy.action(strategy, :sign_in, %{"token" => token})

    {:ok, second_token} = MagicLink.request_token_for(strategy, %User{email: email}, [])
    assert {:ok, second_user} = Strategy.action(strategy, :sign_in, %{"token" => second_token})

    assert first_user.id == second_user.id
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
    admin_user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Admin", admin: true, user_id: admin_user.id})

    assert {:ok, [_ | _]} = Ash.read(User, actor: admin_user)
  end
end
