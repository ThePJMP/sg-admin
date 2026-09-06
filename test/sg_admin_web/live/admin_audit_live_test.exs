defmodule SgAdminWeb.AdminAuditLiveTest do
  @moduledoc """
  Registro de auditoría (`/admin/auditoria`) — `design_handoff_admin` §8,
  PLAN.md Etapa 9: solo admins, lectura del paper trail con quién / cuándo /
  qué.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.{Accounts, Groups}

  defp admin_actor do
    user =
      Ash.Seed.seed!(Accounts.User, %{
        email: "admin-#{System.unique_integer([:positive])}@x.mx",
        admin: true
      })

    Ash.Seed.seed!(Accounts.Profile, %{name: "Admin", user_id: user.id})
    user
  end

  test "a non-admin is redirected away", %{conn: conn} do
    user = Ash.Seed.seed!(Accounts.User, %{email: "u-#{System.unique_integer([:positive])}@x.mx"})
    Ash.Seed.seed!(Accounts.Profile, %{name: "Reg", user_id: user.id})

    assert {:error, {:redirect, %{to: "/"}}} =
             conn |> log_in_user(user) |> live(~p"/admin/auditoria")
  end

  test "an admin sees recent changes with who / what / the concrete diff", %{conn: conn} do
    admin = admin_actor()
    org = Groups.create_organization!(%{name: "Iglesia"}, actor: admin)
    group = Groups.create_group!(%{name: "Célula Vieja", organization_id: org.id}, actor: admin)
    Groups.update_group!(group, %{name: "Célula Nueva"}, actor: admin)

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/admin/auditoria")

    assert html =~ "Registro de auditoría"
    assert html =~ to_string(admin.email)
    assert html =~ "Actualizó"
    assert html =~ "Célula Vieja → Célula Nueva"
  end

  test "the empty state shows when there is nothing recorded", %{conn: conn} do
    admin = admin_actor()

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/admin/auditoria")

    assert html =~ "Todavía no hay nada registrado"
  end
end
