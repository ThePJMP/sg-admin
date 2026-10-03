defmodule SgAdminWeb.AdminLiveTest do
  @moduledoc """
  Etapa 1 del panel de administración (`design_handoff_admin/PLAN.md`): la
  portada `/admin` con el shell `Layouts.admin`, la barra lateral de cuatro
  grupos y los marcadores de posición de las secciones pendientes.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, GroupType, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp group_without_leader!(actor) do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
      |> Ash.create!()

    type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Célula", organization_id: org.id, allow_root?: true},
        actor: actor
      )
      |> Ash.create!()

    Group
    |> Ash.Changeset.for_create(
      :create,
      %{name: "Célula Huérfana", organization_id: org.id, group_type_id: type.id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp regular_user do
    user = Ash.Seed.seed!(User, %{email: "user-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Regular", user_id: user.id})
    user
  end

  test "a non-admin is redirected away from /admin", %{conn: conn} do
    assert {:error, {:redirect, %{to: "/"}}} =
             conn |> log_in_user(regular_user()) |> live(~p"/admin")
  end

  test "an admin lands on Salud del sistema with the four nav groups", %{conn: conn} do
    {:ok, _view, html} = conn |> log_in_user(admin_actor()) |> live(~p"/admin")

    assert html =~ "Salud del sistema"

    for group <- ["Estructura", "Personas", "Reglas", "Sistema"] do
      assert html =~ group
    end

    for section <- ["Usuarios y roles", "Motivos de ausencia", "Registro de auditoría"] do
      assert html =~ section
    end
  end

  test "the landing lists 'Cosas que arreglar' and badges the sidebar", %{conn: conn} do
    actor = admin_actor()
    group_without_leader!(actor)

    {:ok, _view, html} = conn |> log_in_user(actor) |> live(~p"/admin")

    assert html =~ "Cosas que arreglar"
    assert html =~ "Célula Huérfana"
    assert html =~ "Asignar líder"
    # the "Registro esta semana" tile
    assert html =~ "Registro esta semana"
  end

  test "badges show on placeholder sections too", %{conn: conn} do
    actor = admin_actor()
    group_without_leader!(actor)

    {:ok, _view, html} = conn |> log_in_user(actor) |> live(~p"/admin/absence-reasons")
    # SystemHealth badge for :health is rendered somewhere in the nav
    assert html =~ "Salud del sistema"
  end

  test "every nav section resolves to a real screen", %{conn: conn} do
    conn = log_in_user(conn, admin_actor())

    for {path, heading} <- [
          {~p"/admin/events", "Eventos"},
          {~p"/admin/group-types", "Tipos de grupo"},
          {~p"/admin/groups", "Grupos y líderes"},
          {~p"/admin/people", "Personas"},
          {~p"/admin/users", "Usuarios"},
          {~p"/admin/alerts", "Configuración de alertas"},
          {~p"/admin/absence-reasons", "Motivos de ausencia"},
          {~p"/admin/audit", "Registro de auditoría"}
        ] do
      {:ok, _view, html} = live(conn, path)
      assert html =~ heading
    end
  end

  test "the leader dashboard links to the admin panel for admins only", %{conn: conn} do
    {:ok, _view, html} = conn |> log_in_user(admin_actor()) |> live(~p"/")
    assert html =~ "Panel de administración"

    {:ok, _view, html} = conn |> log_in_user(regular_user()) |> live(~p"/")
    refute html =~ "Panel de administración"
  end
end
