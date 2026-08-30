defmodule SgAdminWeb.AdminGroupTypesLiveTest do
  @moduledoc """
  Covers admin-only management of `GroupType`s and `GroupTypeNesting` rules
  for a single `Organization` at `/admin/group-types/:organization_id`.
  """
  use SgAdminWeb.ConnCase, async: true

  require Ash.Query

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{GroupType, GroupTypeNesting, Organization}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp regular_user do
    user = Ash.Seed.seed!(User, %{email: "user-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Regular", user_id: user.id})
    user
  end

  defp create_organization!(actor, name \\ "Test Organization") do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: name}, actor: actor)
    |> Ash.create!()
  end

  defp create_group_type!(actor, org_id, name) do
    GroupType
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org_id}, actor: actor)
    |> Ash.create!()
  end

  test "a non-admin is redirected away", %{conn: conn} do
    admin = admin_actor()
    user = regular_user()
    org = create_organization!(admin)

    assert {:error, {:redirect, %{to: "/"}}} =
             conn
             |> log_in_user(user)
             |> live(~p"/admin/group-types/#{org.id}")
  end

  test "an admin can create a group type and delete it", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/group-types/#{org.id}")

    view
    |> form("form[phx-submit='create_group_type']", %{"name" => "Red"})
    |> render_submit()

    assert has_element?(view, "span", "Red")

    [group_type] =
      GroupType
      |> Ash.Query.filter(organization_id == ^org.id)
      |> Ash.read!(actor: admin)

    view
    |> element("button[phx-click='destroy_group_type'][phx-value-id='#{group_type.id}']")
    |> render_click()

    refute has_element?(view, "span", "Red")
  end

  test "an admin can toggle a nesting rule on and off, including self-nesting", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    red = create_group_type!(admin, org.id, "Red")
    zona = create_group_type!(admin, org.id, "Zona")

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/group-types/#{org.id}")

    checkbox_selector =
      "input[phx-value-parent-id='#{red.id}'][phx-value-child-id='#{zona.id}']"

    refute view |> element(checkbox_selector) |> render() =~ "checked"

    view
    |> element(checkbox_selector)
    |> render_click(%{"parent-id" => red.id, "child-id" => zona.id})

    assert view |> element(checkbox_selector) |> render() =~ "checked"

    assert Ash.exists?(
             Ash.Query.filter(GroupTypeNesting, parent_type_id == ^red.id and child_type_id == ^zona.id),
             actor: admin
           )

    self_checkbox_selector =
      "input[phx-value-parent-id='#{zona.id}'][phx-value-child-id='#{zona.id}']"

    view
    |> element(self_checkbox_selector)
    |> render_click(%{"parent-id" => zona.id, "child-id" => zona.id})

    assert view |> element(self_checkbox_selector) |> render() =~ "checked"

    view
    |> element(checkbox_selector)
    |> render_click(%{"parent-id" => red.id, "child-id" => zona.id})

    refute view |> element(checkbox_selector) |> render() =~ "checked"

    refute Ash.exists?(
             Ash.Query.filter(GroupTypeNesting, parent_type_id == ^red.id and child_type_id == ^zona.id),
             actor: admin
           )
  end

  test "an admin can toggle shows_nested_members? on a group type", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    group_type = create_group_type!(admin, org.id, "Red")

    refute group_type.settings && group_type.settings.shows_nested_members?

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/group-types/#{org.id}")

    checkbox_selector =
      "input[phx-click='toggle_setting'][phx-value-id='#{group_type.id}'][phx-value-setting='shows_nested_members?']"

    refute view |> element(checkbox_selector) |> render() =~ "checked"

    view |> element(checkbox_selector) |> render_click()

    assert Ash.get!(GroupType, group_type.id, actor: admin).settings.shows_nested_members?
    assert view |> element(checkbox_selector) |> render() =~ "checked"

    view |> element(checkbox_selector) |> render_click()

    refute Ash.get!(GroupType, group_type.id, actor: admin).settings.shows_nested_members?
  end

  test "an admin can toggle allow_direct_members? on a group type", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    group_type = create_group_type!(admin, org.id, "Red")

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/group-types/#{org.id}")

    checkbox_selector =
      "input[phx-click='toggle_setting'][phx-value-id='#{group_type.id}'][phx-value-setting='allow_direct_members?']"

    assert view |> element(checkbox_selector) |> render() =~ "checked"

    view |> element(checkbox_selector) |> render_click()

    refute Ash.get!(GroupType, group_type.id, actor: admin).settings.allow_direct_members?
    refute view |> element(checkbox_selector) |> render() =~ "checked"
  end

  test "an admin can change member_creation_mode on a group type", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    group_type = create_group_type!(admin, org.id, "Red")

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/group-types/#{org.id}")

    form_selector = "form[phx-change='set_member_creation_mode'][phx-value-id='#{group_type.id}']"

    view
    |> element(form_selector)
    |> render_change(%{"member_creation_mode" => "requires_approval"})

    assert Ash.get!(GroupType, group_type.id, actor: admin).settings.member_creation_mode ==
             :requires_approval

    view
    |> element(form_selector)
    |> render_change(%{"member_creation_mode" => "disabled"})

    assert Ash.get!(GroupType, group_type.id, actor: admin).settings.member_creation_mode ==
             :disabled
  end

  test "an admin can create a group type marked allow_root? and toggle it after creation", %{
    conn: conn
  } do
    admin = admin_actor()
    org = create_organization!(admin)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/group-types/#{org.id}")

    view
    |> form("form[phx-submit='create_group_type']", %{"name" => "Red", "allow_root?" => "on"})
    |> render_submit()

    [group_type] =
      GroupType
      |> Ash.Query.filter(organization_id == ^org.id)
      |> Ash.read!(actor: admin)

    assert group_type.allow_root?

    root_checkbox_selector = "input[phx-click='toggle_allow_root'][phx-value-id='#{group_type.id}']"
    assert view |> element(root_checkbox_selector) |> render() =~ "checked"

    view
    |> element(root_checkbox_selector)
    |> render_click()

    refute Ash.get!(GroupType, group_type.id, actor: admin).allow_root?
  end
end
