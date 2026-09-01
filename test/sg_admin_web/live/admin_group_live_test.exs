defmodule SgAdminWeb.AdminGroupLiveTest do
  @moduledoc """
  `/admin/grupos/:id` (`design_handoff_admin` "Detalle de grupo", PLAN.md
  Etapa 4b): edit name/type/red, change the leader, add/remove members,
  and the destructive zone.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, GroupType, Membership, Organization}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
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

  defp group!(actor, org, name, opts \\ []) do
    Group
    |> Ash.Changeset.for_create(
      :create,
      %{
        name: name,
        organization_id: org.id,
        group_type_id: Keyword.get(opts, :group_type_id),
        parent_id: Keyword.get(opts, :parent_id)
      },
      actor: actor
    )
    |> Ash.create!()
  end

  defp person!(actor, name) do
    Profile
    |> Ash.Changeset.for_create(
      :create_roster_member,
      %{first_name: name, paternal_last_name: "X"},
      actor: actor
    )
    |> Ash.create!()
  end

  defp member!(actor, group, profile, role \\ :member) do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: profile.id, group_id: group.id, role: role},
      actor: actor
    )
    |> Ash.create!()
  end

  test "renders the group with its leader and members", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Célula")
    group = group!(admin, org, "Célula Centro", group_type_id: type.id)
    leader = person!(admin, "Marcela")
    member = person!(admin, "Sofía")
    member!(admin, group, leader, :leader)
    member!(admin, group, member)

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/admin/grupos/#{group.id}")

    assert html =~ "Célula Centro"
    assert html =~ "Marcela"
    assert html =~ "Sofía"
    assert html =~ "Líder de grupo" or html =~ "Sin acceso"
  end

  test "saving updates name and type", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type_a = type!(admin, org, "Célula")
    type_b = type!(admin, org, "Discipulado")
    group = group!(admin, org, "Grupo A", group_type_id: type_a.id)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/grupos/#{group.id}")

    view
    |> form("#group-form", %{"name" => "Grupo Renombrado", "group_type_id" => type_b.id})
    |> render_submit()

    reloaded = Ash.get!(Group, group.id, actor: admin)
    assert reloaded.name == "Grupo Renombrado"
    assert reloaded.group_type_id == type_b.id
  end

  test "changing the leader demotes the old one", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    group = group!(admin, org, "Grupo A")
    old = person!(admin, "Vieja Líder")
    new = person!(admin, "Nueva Líder")
    old_m = member!(admin, group, old, :leader)
    new_m = member!(admin, group, new)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/grupos/#{group.id}")

    view |> element("button", "Cambiar líder") |> render_click()

    view
    |> form("form[phx-submit='set_leader']", %{"membership_id" => new_m.id})
    |> render_submit()

    assert Ash.get!(Membership, new_m.id, actor: admin).role == :leader
    assert Ash.get!(Membership, old_m.id, actor: admin).role == :member
  end

  test "removing a member deactivates the membership", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    group = group!(admin, org, "Grupo A")
    p = person!(admin, "Persona")
    m = member!(admin, group, p)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/grupos/#{group.id}")

    view
    |> element("button[phx-click='remove_member'][phx-value-id='#{m.id}']")
    |> render_click()

    refute Ash.get!(Membership, m.id, actor: admin).active
  end

  test "archiving from the destructive zone returns to the list", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    group = group!(admin, org, "Grupo A")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/grupos/#{group.id}")

    assert {:error, {:live_redirect, %{to: "/admin/grupos"}}} =
             view |> element("button[phx-click='archive']") |> render_click()

    assert Ash.get!(Group, group.id, actor: admin, not_found_error?: false) == nil
  end
end
