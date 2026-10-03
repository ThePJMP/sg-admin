defmodule SgAdminWeb.AdminGroupTypesTableLiveTest do
  @moduledoc """
  `/admin/group-types` (`design_handoff_admin` §3, PLAN.md Etapa 4): flags a type
  with no reporting event, and archive/restore through Etapa 2a.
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

  test "flags a type with no reporting event and lists one that has it", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    reporting = type!(admin, org, "Célula")
    _orphan = type!(admin, org, "Liderazgo")

    group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Célula A", organization_id: org.id, group_type_id: reporting.id},
        actor: admin
      )
      |> Ash.create!()

    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        group_id: group.id,
        title: "Culto",
        is_recurring?: true,
        weekday: 7,
        tracks_attendance?: true,
        reporting_group_type_id: reporting.id
      },
      actor: admin
    )
    |> Ash.create!()

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/admin/group-types")

    assert html =~ "Culto"
    assert html =~ "Sin eventos asignados"
  end

  test "archiving a group type frees its name for reuse", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Zona")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/group-types")

    view
    |> element("button[phx-click='toggle_archive'][phx-value-id='#{type.id}']")
    |> render_click()

    refute has_element?(view, "td", "Zona")

    # same name is free again
    assert %GroupType{} = type!(admin, org, "Zona")
  end

  test "'solo sin eventos asignados' checkbox filter", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    reporting = type!(admin, org, "Célula")
    _orphan = type!(admin, org, "Liderazgo")

    group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Célula A", organization_id: org.id, group_type_id: reporting.id},
        actor: admin
      )
      |> Ash.create!()

    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        group_id: group.id,
        title: "Culto",
        is_recurring?: true,
        weekday: 7,
        tracks_attendance?: true,
        reporting_group_type_id: reporting.id
      },
      actor: admin
    )
    |> Ash.create!()

    {:ok, view, _} = conn |> log_in_user(admin) |> live(~p"/admin/group-types")

    view
    |> form("#admin-group-types-filter-form", %{"filters" => %{"sin_eventos" => "true"}})
    |> render_change()

    html = render(view)
    assert html =~ "Liderazgo"
    refute html =~ "Célula"
  end
end
