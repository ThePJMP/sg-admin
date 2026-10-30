defmodule SgAdminWeb.SignupLiveRateLimitTest do
  @moduledoc """
  The per-IP throttle as wired into `SignupLive`: after 5 submissions in the
  window the form answers with the same "gracias" page but creates nothing.
  Not async — every test client shares one peer address, so this module must
  not overlap with other signups, and it resets the bucket before and after.
  """
  use SgAdminWeb.ConnCase, async: false
  require Ash.Query

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Group, Organization}

  defp reset_bucket, do: :ets.match_delete(SgAdmin.RateLimiter, {{:_, :public_signup}, :_})

  setup do
    reset_bucket()
    on_exit(&reset_bucket/0)
  end

  defp group_with_token! do
    admin =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: admin.id})

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Test Org"}, actor: admin)
      |> Ash.create!()

    group =
      Group
      |> Ash.Changeset.for_create(:create, %{name: "Los Olivos", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    {:ok, group} = Groups.rotate_group_signup_token(group, actor: admin)
    group
  end

  test "the sixth submission from one address is swallowed", %{conn: conn} do
    group = group_with_token!()
    {:ok, view, _html} = live(conn, ~p"/signup/#{group.public_signup_token}")

    for n <- 1..5 do
      {:ok, view, _} = live(conn, ~p"/signup/#{group.public_signup_token}")

      view
      |> form("form", %{
        "signup" => %{"first_name" => "Persona#{n}", "paternal_last_name" => "Ok"}
      })
      |> render_submit()
    end

    view
    |> form("form", %{"signup" => %{"first_name" => "Sexta", "paternal_last_name" => "Ok"}})
    |> render_submit()

    assert render(view) =~ "Demasiados intentos"

    assert [_ | _] =
             Profile |> Ash.Query.filter(name == "Persona5 Ok") |> Ash.read!(authorize?: false)

    assert [] = Profile |> Ash.Query.filter(name == "Sexta Ok") |> Ash.read!(authorize?: false)
  end

  defp submit(conn, group, ip, name) do
    {:ok, view, _} =
      conn
      |> Plug.Conn.put_private(:live_view_connect_info, %{
        x_headers: [{"x-forwarded-for", "9.9.9.9, " <> ip}]
      })
      |> live(~p"/signup/#{group.public_signup_token}")

    view
    |> form("form", %{"signup" => %{"first_name" => name, "paternal_last_name" => "Ok"}})
    |> render_submit()

    view
  end

  test "the client IP comes from x-forwarded-for, so other addresses are not blocked",
       %{conn: conn} do
    group = group_with_token!()
    for n <- 1..5, do: submit(conn, group, "1.1.1.1", "Uno#{n}")

    assert render(submit(conn, group, "1.1.1.1", "Bloqueada")) =~ "Demasiados intentos"

    refute render(submit(conn, group, "2.2.2.2", "Otra")) =~ "Demasiados intentos"
    assert [_] = Profile |> Ash.Query.filter(name == "Otra Ok") |> Ash.read!(authorize?: false)
  end
end
