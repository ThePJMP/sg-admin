defmodule SgAdminWeb.AdminUsersLiveTest do
  @moduledoc """
  Tabla de Usuarios y roles (`/admin/users`) — `design_handoff_admin` §3 · §4,
  PLAN.md Etapa 6: la tabla la maneja el `User`, un usuario sin ficha se
  marca "Sin ficha de persona" en rojo, e "Invitar usuario" ofrece vincular
  una ficha existente antes de crear una nueva.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import Swoosh.TestAssertions

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, Membership, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp regular_user do
    user = Ash.Seed.seed!(User, %{email: "user-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Regular", user_id: user.id})
    {user, profile}
  end

  test "a non-admin is redirected away from /admin/users", %{conn: conn} do
    {user, _profile} = regular_user()

    assert {:error, {:redirect, %{to: "/"}}} =
             conn |> log_in_user(user) |> live(~p"/admin/users")
  end

  test "an admin sees linked and profile-less users, with the alert pill", %{conn: conn} do
    admin = admin_actor()
    {_user, linked} = regular_user()
    Ash.Seed.seed!(User, %{email: "solo@example.com"})

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/users")

    html = render(view)
    assert html =~ linked.name
    assert html =~ "solo@example.com"
    assert html =~ "Sin ficha de persona"
    assert html =~ "Nunca"
  end

  test "a user leading a group shows 'Líder de grupo' and its name as scope", %{conn: conn} do
    admin = admin_actor()
    {_user, profile} = regular_user()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    group =
      Group
      |> Ash.Changeset.for_create(:create, %{name: "Célula Centro", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: profile.id, group_id: group.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/users")

    html = render(view)
    assert html =~ "Líder de grupo"
    assert html =~ "Célula Centro"
  end

  test "'solo sin ficha' checkbox and the suspended filter", %{conn: conn} do
    admin = admin_actor()
    {_user, linked} = regular_user()
    Ash.Seed.seed!(User, %{email: "solo@example.com"})
    Ash.Seed.seed!(User, %{email: "suspendido@example.com", suspended?: true})

    {:ok, view, _} = conn |> log_in_user(admin) |> live(~p"/admin/users")

    view
    |> form("#admin-users-filter-form", %{"filters" => %{"sin_ficha" => "true"}})
    |> render_change()

    html = render(view)
    assert html =~ "solo@example.com"
    refute html =~ linked.name

    {:ok, view, _} = conn |> log_in_user(admin) |> live(~p"/admin/users")

    view
    |> form("#admin-users-filter-form", %{"filters" => %{"suspended?" => "true"}})
    |> render_change()

    html = render(view)
    assert html =~ "suspendido@example.com"
    refute html =~ "solo@example.com"
  end

  test "inviting an email links the offered existing ficha and sends a magic link", %{conn: conn} do
    admin = admin_actor()

    ficha =
      Profile
      |> Ash.Changeset.for_create(
        :create_roster_member,
        %{first_name: "Marcela", paternal_last_name: "Ruiz"},
        actor: admin
      )
      |> Ash.create!()

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/users")

    view |> element("button", "Invitar usuario") |> render_click()

    # searching offers the existing ficha
    view
    |> form("#invite-form", %{"email" => "marcela@iglesia.mx", "persona_q" => "marcela"})
    |> render_change()

    view |> element("button[phx-value-id='#{ficha.id}']") |> render_click()

    view
    |> form("#invite-form", %{"email" => "marcela@iglesia.mx"})
    |> render_submit()

    assert render(view) =~ "Invitación enviada a marcela@iglesia.mx"

    user = Ash.get!(User, %{email: "marcela@iglesia.mx"}, actor: admin)
    linked = Ash.get!(Profile, ficha.id, actor: admin, load: [:user])
    assert linked.user_id == user.id

    assert_email_sent(fn email -> email.to == [{"", "marcela@iglesia.mx"}] end)
  end

  test "inviting with 'Sin ficha' creates only the credential", %{conn: conn} do
    admin = admin_actor()

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/users")

    view |> element("button", "Invitar usuario") |> render_click()
    view |> element("button", "Sin ficha") |> render_click()

    view
    |> form("#invite-form", %{"email" => "tecnico@iglesia.mx"})
    |> render_submit()

    user = Ash.get!(User, %{email: "tecnico@iglesia.mx"}, actor: admin)
    assert user
    assert render(view) =~ "Sin ficha de persona"
  end
end
