defmodule SgAdminWeb.OnboardingLiveTest do
  @moduledoc """
  Covers creating the initial `Profile` on first login, per PLAN.md step 2.
  Regression test for a bug where the fixed `user_id` was lost on submit
  because it was passed via `AshPhoenix.Form.for_create/3`'s `params:`,
  which `AshPhoenix.Form.submit/2` fully replaces rather than merges with
  the form's own params.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.User

  test "submitting the onboarding form creates a Profile and navigates home", %{conn: conn} do
    user = Ash.Seed.seed!(User, %{email: "onboarding-#{System.unique_integer()}@example.com"})

    {:ok, view, _html} =
      conn
      |> log_in_user(user)
      |> live(~p"/onboarding")

    view
    |> form("#onboarding-form",
      form: %{
        first_name: "Pablo",
        paternal_last_name: "May",
        phone: "9981037406",
        occupation: "Ingeniero",
        address: "Calle Falsa 123"
      }
    )
    |> render_submit()

    assert_redirect(view, ~p"/")

    profile = Ash.load!(user, :profile, authorize?: false).profile
    assert profile.name == "Pablo May"
    assert profile.phone == "9981037406"
    assert profile.occupation == "Ingeniero"
    assert profile.address == "Calle Falsa 123"
    assert profile.user_id == user.id
  end

  test "offers a sign-out link so a user is not trapped on onboarding", %{conn: conn} do
    user = Ash.Seed.seed!(User, %{email: "trapped-#{System.unique_integer()}@example.com"})

    {:ok, _view, html} =
      conn
      |> log_in_user(user)
      |> live(~p"/onboarding")

    assert html =~ ~p"/sign-out"
    assert html =~ "Cerrar sesión"
  end

  test "a user who already has a profile is redirected away from onboarding", %{conn: conn} do
    user = Ash.Seed.seed!(User, %{email: "hasprofile-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Ya Tengo Perfil", user_id: user.id})

    {:error, {:live_redirect, %{to: "/"}}} =
      conn
      |> log_in_user(user)
      |> live(~p"/onboarding")
  end
end
