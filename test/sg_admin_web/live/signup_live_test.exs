defmodule SgAdminWeb.SignupLiveTest do
  @moduledoc """
  Alta pública sin login (`design_handoff_asistencia` ETAPA_9.md §5e):
  token inválido/de un grupo archivado responde con la misma página neutra
  (§8: no enumerar), el honeypot no crea nada, y un envío válido crea el
  `Profile`.
  """
  use SgAdminWeb.ConnCase, async: true
  require Ash.Query

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Group, GroupType, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp group_with_token! do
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

    {:ok, group} = Groups.rotate_group_signup_token(group, actor: admin)
    group
  end

  test "an invalid token shows the neutral page", %{conn: conn} do
    {:ok, _view, html} = live(conn, ~p"/registro/does-not-exist")
    assert html =~ "Este enlace ya no está activo"
  end

  test "a valid token shows the signup form and a real submission creates the Profile", %{
    conn: conn
  } do
    group = group_with_token!()

    {:ok, view, html} = live(conn, ~p"/registro/#{group.public_signup_token}")
    assert html =~ "Regístrate con #{group.name}"

    view
    |> form("form", %{
      "signup" => %{
        "first_name" => "Visita",
        "paternal_last_name" => "Nueva",
        "phone" => "5551234567",
        "how_did_you_hear" => ""
      }
    })
    |> render_submit()

    assert render(view) =~ "¡Gracias por registrarte!"

    assert [profile] =
             Profile
             |> Ash.Query.filter(name == "Visita Nueva")
             |> Ash.read!(authorize?: false)

    assert profile.phone == "+525551234567"
    refute profile.photo_consent
    assert profile.photo_consent_at == nil
  end

  test "checking the consent box stamps photo_consent_at (ETAPA_9.md §9c)", %{conn: conn} do
    group = group_with_token!()

    {:ok, view, _html} = live(conn, ~p"/registro/#{group.public_signup_token}")

    view
    |> form("form", %{
      "signup" => %{
        "first_name" => "Con",
        "paternal_last_name" => "Permiso",
        "photo_consent" => "true"
      }
    })
    |> render_submit()

    assert [profile] =
             Profile
             |> Ash.Query.filter(name == "Con Permiso")
             |> Ash.read!(authorize?: false)

    assert profile.photo_consent
    assert profile.photo_consent_at != nil
  end

  test "the honeypot field silently no-ops instead of creating a Profile", %{conn: conn} do
    group = group_with_token!()

    {:ok, view, _html} = live(conn, ~p"/registro/#{group.public_signup_token}")

    view
    |> form("form", %{
      "signup" => %{
        "first_name" => "Bot",
        "paternal_last_name" => "Spam",
        "website" => "http://spam.example"
      }
    })
    |> render_submit()

    assert render(view) =~ "¡Gracias por registrarte!"

    assert [] =
             Profile
             |> Ash.Query.filter(name == "Bot Spam")
             |> Ash.read!(authorize?: false)
  end

  test "an empty token shows the neutral page", %{conn: conn} do
    # `/registro/` with no segment doesn't route; a whitespace-only token is the closest
    # thing a visitor can type, and must not match a group with no token.
    {:ok, _view, html} = live(conn, ~p"/registro/%20")
    assert html =~ "Este enlace ya no está activo"
  end

  test "a revoked token (rotated away) shows the neutral page", %{conn: conn} do
    group = group_with_token!()
    old_token = group.public_signup_token
    {:ok, _} = Groups.rotate_group_signup_token(group, actor: admin_actor())

    {:ok, _view, html} = live(conn, ~p"/registro/#{old_token}")
    assert html =~ "Este enlace ya no está activo"
  end

  test "submitting on the neutral page creates nothing", %{conn: conn} do
    {:ok, view, _html} = live(conn, ~p"/registro/does-not-exist")

    render_hook(view, "save", %{
      "signup" => %{"first_name" => "Fantasma", "paternal_last_name" => "X"}
    })

    assert [] = Profile |> Ash.Query.filter(name == "Fantasma X") |> Ash.read!(authorize?: false)
    assert render(view) =~ "Este enlace ya no está activo"
  end

  test "an invalid submission re-renders the form with the error and creates nothing", %{
    conn: conn
  } do
    group = group_with_token!()
    {:ok, view, _html} = live(conn, ~p"/registro/#{group.public_signup_token}")

    html =
      view
      |> form("form", %{"signup" => %{"first_name" => "", "paternal_last_name" => "Sin Nombre"}})
      |> render_submit()

    refute html =~ "¡Gracias por registrarte!"
    assert html =~ "text-error"

    assert [] =
             Profile
             |> Ash.Query.filter(paternal_last_name == "Sin Nombre")
             |> Ash.read!(authorize?: false)
  end
end
