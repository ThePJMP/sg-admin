defmodule SgAdminWeb.AdminEventsLiveTest do
  @moduledoc """
  `/admin/eventos` (`design_handoff_admin` §3, PLAN.md Etapa 4): search,
  Activos/Todos, and archive/restore through the real `Event` archival
  actions from Etapa 2b.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Event, Group, GroupType, Organization}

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

  defp type!(actor, org, name) do
    GroupType
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, organization_id: org.id, allow_root?: true},
      actor: actor
    )
    |> Ash.create!()
  end

  defp group!(actor, org, name, type) do
    Group
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, organization_id: org.id, group_type_id: type.id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp event!(actor, group, type, title, weekday \\ 7) do
    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        group_id: group.id,
        title: title,
        is_recurring?: true,
        weekday: weekday,
        tracks_attendance?: true,
        reporting_group_type_id: type.id
      },
      actor: actor
    )
    |> Ash.create!()
  end

  test "a non-admin is redirected away", %{conn: conn} do
    user = Ash.Seed.seed!(User, %{email: "user-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Regular", user_id: user.id})

    assert {:error, {:redirect, %{to: "/"}}} =
             conn |> log_in_user(user) |> live(~p"/admin/eventos")
  end

  test "lists events and filters by search", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Célula")
    group = group!(admin, org, "Célula Centro", type)
    event!(admin, group, type, "Culto dominical", 7)
    event!(admin, group, type, "Reunión de grupo", 3)

    {:ok, view, html} = conn |> log_in_user(admin) |> live(~p"/admin/eventos")

    assert html =~ "Culto dominical"
    assert html =~ "Reunión de grupo"

    view
    |> form("#admin-events-filter-form", %{"search" => "culto"})
    |> render_change()

    # Cinder syncs search to the URL; the filtered result lands after the patch.
    html = render(view)
    assert html =~ "Culto dominical"
    refute html =~ "Reunión de grupo"
  end

  test "each row has an explicit 'Abrir' action to its detail page (design_handoff_admin §3)", %{
    conn: conn
  } do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Célula")
    group = group!(admin, org, "Célula Centro", type)
    event = event!(admin, group, type, "Culto dominical", 7)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/eventos")

    assert has_element?(view, "td", "Culto dominical")
    assert has_element?(view, "a[href='/admin/eventos/#{event.id}']", "Abrir")
  end

  test "archiving an event hides it from Activos and shows it under Todos", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Célula")
    group = group!(admin, org, "Célula Centro", type)
    event = event!(admin, group, type, "Culto dominical")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/eventos")

    view
    |> element("button[phx-click='toggle_archive'][phx-value-id='#{event.id}']")
    |> render_click()

    refute has_element?(view, "td", "Culto dominical")

    {:ok, view, html} = conn |> log_in_user(admin) |> live(~p"/admin/eventos?filtro=todos")
    assert html =~ "Culto dominical"
    assert html =~ "Archivado"

    view
    |> element("button[phx-click='toggle_archive'][phx-value-id='#{event.id}']")
    |> render_click()

    assert has_element?(view, "td", "Activo")
  end

  test "filters by 'Define presencia'", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Célula")
    group = group!(admin, org, "Célula Centro", type)

    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        group_id: group.id,
        title: "Define presencia",
        is_recurring?: true,
        weekday: 7,
        tracks_attendance?: true,
        defines_presence?: true,
        reporting_group_type_id: type.id
      },
      actor: admin
    )
    |> Ash.create!()

    event!(admin, group, type, "No define", 3)

    {:ok, view, _} = conn |> log_in_user(admin) |> live(~p"/admin/eventos")

    view
    |> form("#admin-events-filter-form", %{"filters" => %{"defines_presence?" => "true"}})
    |> render_change()

    html = render(view)
    assert html =~ "Define presencia"
    refute html =~ "No define"
  end
end
