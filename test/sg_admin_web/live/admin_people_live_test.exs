defmodule SgAdminWeb.AdminPeopleLiveTest do
  @moduledoc """
  Tabla de Personas (`/admin/personas`) — `design_handoff_admin` §3 · §4,
  PLAN.md Etapa 6: grupo/red, última asistencia, la columna Acceso
  ("Sin acceso" en plano / rol como pastilla) y el marcado de duplicados.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, Membership, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp org!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
    |> Ash.create!()
  end

  defp group!(actor, org, name, parent_id \\ nil) do
    Group
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, organization_id: org.id, parent_id: parent_id},
      actor: actor
    )
    |> Ash.create!()
  end

  test "a non-admin is redirected away", %{conn: conn} do
    user = Ash.Seed.seed!(User, %{email: "u-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Reg", user_id: user.id})

    assert {:error, {:redirect, %{to: "/"}}} =
             conn |> log_in_user(user) |> live(~p"/admin/personas")
  end

  test "a person's group, its root as red, and 'Sin acceso' in plain text", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    red = group!(admin, org, "Red Norte")
    cell = group!(admin, org, "Célula Centro", red.id)

    profile = Ash.Seed.seed!(Profile, %{name: "Andrés Guzmán"})

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: profile.id, group_id: cell.id, role: :member},
      actor: admin
    )
    |> Ash.create!()

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/personas")

    html = render(view)
    assert html =~ "Andrés Guzmán"
    assert html =~ "Célula Centro"
    assert html =~ "Red Norte"
    assert html =~ "Sin acceso"
    assert html =~ "Nunca"
  end

  test "a person with no group is flagged, an admin-linked person shows their role", %{conn: conn} do
    admin = admin_actor()
    Ash.Seed.seed!(Profile, %{name: "Ricardo Tello"})

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/personas")

    html = render(view)
    assert html =~ "Ricardo Tello"
    assert html =~ "Sin grupo"
    # the seeded admin actor's own ficha
    assert html =~ "Administrador"
  end

  test "two fichas sharing a phone are marked Duplicado", %{conn: conn} do
    admin = admin_actor()
    Ash.Seed.seed!(Profile, %{name: "Sofía Martínez", phone: "55 1842 7730"})
    Ash.Seed.seed!(Profile, %{name: "Sofia Martinez R.", phone: "5518427730"})

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/personas")

    assert render(view) =~ "Duplicado"
  end

  test "archiving a person from the table drops them from the Activos segment", %{conn: conn} do
    admin = admin_actor()
    profile = Ash.Seed.seed!(Profile, %{name: "Julio Bermúdez"})

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/personas")

    view
    |> element("button[phx-click='toggle_archive'][phx-value-id='#{profile.id}']")
    |> render_click()

    refute render(view) =~ "Julio Bermúdez"

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/personas?filtro=todos")
    assert render(view) =~ "Julio Bermúdez"
  end

  test "the 'Nueva persona' modal offers a match before letting you create one", %{conn: conn} do
    admin = admin_actor()
    Ash.Seed.seed!(Profile, %{name: "María González"})

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/personas")

    view |> element("button", "Nueva persona") |> render_click()

    # a search that matches offers the existing ficha, no create button
    html = view |> form("#new-person-search", %{"q" => "maria"}) |> render_change()
    assert html =~ "María González"
    refute html =~ "Crear ficha de"

    # a search with no match offers to create
    html = view |> form("#new-person-search", %{"q" => "Ruth Palacios"}) |> render_change()
    assert html =~ "Crear ficha de «Ruth Palacios»"

    {:error, {:live_redirect, %{to: to}}} = render_click(view, "new_create")

    created =
      SgAdmin.Accounts.Profile
      |> Ash.Query.filter(name == "Ruth Palacios")
      |> Ash.read_one!(actor: admin)

    assert to == "/profiles/#{created.id}"
  end
end
