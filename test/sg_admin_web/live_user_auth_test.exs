defmodule SgAdminWeb.LiveUserAuthTest do
  @moduledoc """
  `:ensure_not_suspended` (`design_handoff_admin/PLAN.md` Etapa 2c): a
  suspended user — set when their linked `Profile` gets archived — is bounced
  to the sign-out confirmation instead of reaching an authenticated screen,
  on both the leader routes and the admin routes.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts
  alias SgAdmin.Accounts.{Profile, User}

  defp suspended_user!(opts \\ []) do
    user = Ash.Seed.seed!(User, %{email: "suspended-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Suspendido", user_id: user.id})

    if opts[:admin] do
      Accounts.set_profile_admin!(profile, %{admin: true}, authorize?: false)
    end

    user
    |> Ash.Changeset.for_update(:set_suspended, %{suspended?: true}, authorize?: false)
    |> Ash.update!()
  end

  test "a suspended user is redirected to sign-out from a leader route", %{conn: conn} do
    user = suspended_user!()

    assert {:error, {:redirect, %{to: "/sign-out"}}} =
             conn |> log_in_user(user) |> live(~p"/")
  end

  test "a suspended admin is redirected to sign-out from an admin route", %{conn: conn} do
    user = suspended_user!(admin: true)

    assert {:error, {:redirect, %{to: "/sign-out"}}} =
             conn |> log_in_user(user) |> live(~p"/admin/users")
  end

  test "an active user reaches the leader route normally", %{conn: conn} do
    user = Ash.Seed.seed!(User, %{email: "active-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Activo", user_id: user.id})

    assert {:ok, _view, _html} = conn |> log_in_user(user) |> live(~p"/")
  end
end
