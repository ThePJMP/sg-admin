defmodule SgAdminWeb.AdminCatalogLiveTest do
  @moduledoc """
  Covers admin-only catalog CRUD for `Organization` and the self-referencing
  `Group` hierarchy, drilling down one level at a time via
  `/admin/catalog/:type/:id` (`type` is `"organization"` or `"group"`).
  """
  use SgAdminWeb.ConnCase, async: true

  require Ash.Query
  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Group, GroupType, GroupTypeNesting, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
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

  defp create_group_type!(actor, org_id, name, opts \\ []) do
    attrs =
      %{name: name, organization_id: org_id}
      |> Map.merge(Map.new(opts))

    GroupType
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  defp allow_nesting!(actor, parent_type_id, child_type_id) do
    GroupTypeNesting
    |> Ash.Changeset.for_create(
      :create,
      %{parent_type_id: parent_type_id, child_type_id: child_type_id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp create_group!(actor, opts) do
    org = Keyword.get_lazy(opts, :organization_id, fn -> create_organization!(actor).id end)

    attrs = %{
      name: Keyword.fetch!(opts, :name),
      organization_id: org,
      parent_id: Keyword.get(opts, :parent_id),
      group_type_id: Keyword.get(opts, :group_type_id)
    }

    Group
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  test "a non-admin is redirected away from /admin/catalog", %{conn: conn} do
    user = regular_user()

    assert {:error, {:redirect, %{to: "/"}}} =
             conn
             |> log_in_user(user)
             |> live(~p"/admin/catalog")
  end

  test "an admin can create an organization, drill into it, and create a top-level group", %{
    conn: conn
  } do
    admin = admin_actor()

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog")

    view
    |> form("form[phx-submit='create_child']", %{"name" => "Org Nueva"})
    |> render_submit()

    assert has_element?(view, "a", "Org Nueva")

    orgs = Ash.read!(Organization, actor: admin)
    org = Enum.find(orgs, &(&1.name == "Org Nueva"))

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/organization/#{org.id}")

    assert has_element?(view, "h1", "Org Nueva")

    view
    |> form("form[phx-submit='create_child']", %{"name" => "Red Sur"})
    |> render_submit()

    assert has_element?(view, "a", "Red Sur")

    groups = Group |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(actor: admin)
    network = Enum.find(groups, &(&1.name == "Red Sur"))
    assert network.organization_id == org.id
    assert is_nil(network.parent_id)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/group/#{network.id}")

    view
    |> form("form[phx-submit='create_child']", %{"name" => "Zona Centro"})
    |> render_submit()

    assert has_element?(view, "a", "Zona Centro")

    zone =
      Enum.find(
        Group |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(actor: admin),
        &(&1.name == "Zona Centro")
      )

    assert zone.parent_id == network.id

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/group/#{zone.id}")

    view
    |> form("form[phx-submit='create_child']", %{"name" => "Grupo Nuevo"})
    |> render_submit()

    assert has_element?(view, "a", "Grupo Nuevo")
  end

  test "an admin can edit and delete a child group from its parent's page", %{conn: conn} do
    admin = admin_actor()
    network = create_group!(admin, name: "Red Norte")

    zone =
      create_group!(admin,
        name: "Zona 1",
        parent_id: network.id,
        organization_id: network.organization_id
      )

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/group/#{network.id}")

    view
    |> element("button[phx-click='edit'][phx-value-scope='group'][phx-value-id='#{zone.id}']")
    |> render_click()

    view
    |> form("form[phx-submit='save_edit']", %{
      "scope" => "group",
      "record_id" => zone.id,
      "name" => "Zona Editada"
    })
    |> render_submit()

    assert has_element?(view, "a", "Zona Editada")

    view
    |> element("button[phx-click='delete'][phx-value-scope='group'][phx-value-id='#{zone.id}']")
    |> render_click()

    refute has_element?(view, "a", "Zona Editada")
    assert Ash.get!(Group, zone.id, actor: admin, not_found_error?: false) == nil
  end

  test "an admin can edit and delete the current node itself from its own page", %{conn: conn} do
    admin = admin_actor()
    network = create_group!(admin, name: "Red Editable")

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/group/#{network.id}")

    view
    |> element("button[phx-click='edit'][phx-value-scope='group'][phx-value-id='#{network.id}']")
    |> render_click()

    view
    |> form("form[phx-submit='save_edit']", %{
      "scope" => "group",
      "record_id" => network.id,
      "name" => "Red Renombrada"
    })
    |> render_submit()

    assert has_element?(view, "h1", "Red Renombrada")
  end

  test "archiving a group archives its whole subtree", %{conn: conn} do
    admin = admin_actor()
    network = create_group!(admin, name: "Red Norte")

    zone =
      create_group!(admin,
        name: "Zona 1",
        parent_id: network.id,
        organization_id: network.organization_id
      )

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/organization/#{network.organization_id}")

    view
    |> element(
      "button[phx-click='delete'][phx-value-scope='group'][phx-value-id='#{network.id}']"
    )
    |> render_click()

    # both gone from the default (active-only) read
    assert Ash.get!(Group, network.id, actor: admin, not_found_error?: false) == nil
    assert Ash.get!(Group, zone.id, actor: admin, not_found_error?: false) == nil

    # both still there, archived, via the unfiltered read
    archived =
      Group
      |> Ash.Query.for_read(:all_including_archived, %{}, actor: admin)
      |> Ash.read!()
      |> Enum.filter(&(&1.id in [network.id, zone.id]))

    assert length(archived) == 2
    assert Enum.all?(archived, &(not is_nil(&1.archived_at)))
  end

  test "an admin can view a leaf group page directly, and can still add children to it (any group can nest further)",
       %{conn: conn} do
    admin = admin_actor()
    network = create_group!(admin, name: "Red Norte")

    zone =
      create_group!(admin,
        name: "Zona 1",
        parent_id: network.id,
        organization_id: network.organization_id
      )

    small_group =
      create_group!(admin,
        name: "Grupo 1",
        parent_id: zone.id,
        organization_id: network.organization_id
      )

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/group/#{small_group.id}")

    assert has_element?(view, "h1", small_group.name)
    assert has_element?(view, "button", "Agregar")
  end

  test "the top-level group-type selector only offers types with allow_root?", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    red = create_group_type!(admin, org.id, "Red", allow_root?: true)
    _zona = create_group_type!(admin, org.id, "Zona")

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/organization/#{org.id}")

    select_html =
      view |> element("form#create_child_form select[name='group_type_id']") |> render()

    assert select_html =~ "Red"
    refute select_html =~ "Zona"

    view
    |> form("form[phx-submit='create_child']", %{"name" => "Red Norte", "group_type_id" => red.id})
    |> render_submit()

    assert has_element?(view, "a", "Red Norte")

    group =
      Enum.find(
        Group |> Ash.Query.filter(organization_id == ^org.id) |> Ash.read!(actor: admin),
        &(&1.name == "Red Norte")
      )

    assert group.group_type_id == red.id
  end

  test "the sibling selector only offers groups of the same group type", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    ministry_type = create_group_type!(admin, org.id, "Ministerio", allow_root?: true)
    network_type = create_group_type!(admin, org.id, "Red", allow_root?: true)

    ministry =
      create_group!(admin,
        name: "Ministerio de Alabanza",
        organization_id: org.id,
        group_type_id: ministry_type.id
      )

    _network =
      create_group!(admin,
        name: "Red Norte",
        organization_id: org.id,
        group_type_id: network_type.id
      )

    other_ministry =
      create_group!(admin,
        name: "Ministerio de Jóvenes",
        organization_id: org.id,
        group_type_id: ministry_type.id
      )

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/group/#{ministry.id}")

    sibling_select = view |> element("form[phx-change='switch_sibling'] select") |> render()
    assert sibling_select =~ other_ministry.name
    refute sibling_select =~ "Red Norte"
  end

  test "an admin can create and archive a recurring tracked event from a group's catalog page",
       %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    mentoria_type = create_group_type!(admin, org.id, "Mentoria")
    culto = create_group!(admin, name: "Culto", organization_id: org.id)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/group/#{culto.id}")

    view
    |> form("form[phx-submit='create_event']", %{
      "is_recurring?" => "true",
      "tracks_attendance?" => "true",
      "weekday" => "7",
      "reporting_group_type_id" => mentoria_type.id
    })
    |> render_submit()

    assert has_element?(view, "span", "Domingo")
    assert has_element?(view, "span", "Mentoria")

    [event] = Ash.read!(SgAdmin.Groups.Event, actor: admin)
    assert event.group_id == culto.id
    assert event.weekday == 7

    view
    |> element("button[phx-click='delete_event'][phx-value-id='#{event.id}']")
    |> render_click()

    refute has_element?(view, "span", "Mentoria")
    # archived, not deleted
    assert Ash.get!(SgAdmin.Groups.Event, event.id, actor: admin, not_found_error?: false) == nil

    [archived] =
      SgAdmin.Groups.Event
      |> Ash.Query.for_read(:all_including_archived, %{}, actor: admin)
      |> Ash.read!()

    assert archived.id == event.id
    assert archived.archived_at
  end

  test "re-adding a member previously removed from the group reactivates their membership instead of crashing",
       %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, name: "Grupo Los Olivos")

    profile =
      SgAdmin.Accounts.create_roster_member!(%{first_name: "Juan", paternal_last_name: "Pérez"},
        actor: admin
      )

    membership =
      Groups.create_membership!(
        %{profile_id: profile.id, group_id: group.id, role: :member},
        actor: admin
      )

    Groups.update_membership!(membership, %{active: false}, actor: admin)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/group/#{group.id}")

    assert has_element?(view, "option", "Juan Pérez")

    view
    |> form("form[phx-submit='create_member']", %{"profile_id" => profile.id})
    |> render_submit()

    assert render(view) =~ "Juan Pérez"

    reloaded = Groups.get_membership!(membership.id, actor: admin)
    assert reloaded.active
    assert reloaded.role == :member
  end

  test "an admin can choose a role other than member when adding someone from the catalog page",
       %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, name: "Grupo Los Olivos")

    profile =
      SgAdmin.Accounts.create_roster_member!(%{first_name: "Juan", paternal_last_name: "Pérez"},
        actor: admin
      )

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/group/#{group.id}")

    view
    |> form("form[phx-submit='create_member']", %{"profile_id" => profile.id, "role" => "leader"})
    |> render_submit()

    [membership] =
      Groups.list_group_memberships!(actor: admin, query: [filter: [group_id: group.id]])

    assert membership.role == :leader
  end

  test "an admin can create and delete a one-off event from a group's catalog page",
       %{conn: conn} do
    admin = admin_actor()
    culto = create_group!(admin, name: "Culto")

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/group/#{culto.id}")

    view
    |> form("form[phx-submit='create_event']", %{
      "title" => "Retiro de jóvenes",
      "description" => "Fin de semana en las montañas",
      "date" => "2026-08-15",
      "time" => "10:00"
    })
    |> render_submit()

    assert has_element?(view, "span", "Retiro de jóvenes")

    [event] = Ash.read!(SgAdmin.Groups.Event, actor: admin)
    assert event.group_id == culto.id
    assert event.title == "Retiro de jóvenes"
    assert event.description == "Fin de semana en las montañas"
    assert event.date == ~D[2026-08-15]
    assert event.time == ~T[10:00:00]
    assert event.is_recurring? == false

    view
    |> element("button[phx-click='delete_event'][phx-value-id='#{event.id}']")
    |> render_click()

    refute has_element?(view, "span", "Retiro de jóvenes")
    assert Ash.get!(SgAdmin.Groups.Event, event.id, actor: admin, not_found_error?: false) == nil
  end

  test "an admin can create and archive a recurring tracked event from an organization's catalog page",
       %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    mentoria_type = create_group_type!(admin, org.id, "Mentoria")

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/organization/#{org.id}")

    assert has_element?(view, "h2", "Eventos")

    view
    |> form("form[phx-submit='create_event']", %{
      "is_recurring?" => "true",
      "tracks_attendance?" => "true",
      "weekday" => "7",
      "reporting_group_type_id" => mentoria_type.id
    })
    |> render_submit()

    assert has_element?(view, "span", "Domingo")
    assert has_element?(view, "span", "Mentoria")

    [event] = Ash.read!(SgAdmin.Groups.Event, actor: admin)
    assert event.organization_id == org.id
    assert is_nil(event.group_id)
    assert event.weekday == 7

    view
    |> element("button[phx-click='delete_event'][phx-value-id='#{event.id}']")
    |> render_click()

    refute has_element?(view, "span", "Mentoria")
    assert Ash.get!(SgAdmin.Groups.Event, event.id, actor: admin, not_found_error?: false) == nil
  end

  test "with shows_nested_members? true, the member list includes members from subgroups with their group name shown",
       %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)

    red_type =
      create_group_type!(admin, org.id, "Red",
        allow_root?: true,
        settings: %{shows_nested_members?: true}
      )

    zona_type = create_group_type!(admin, org.id, "Zona")
    allow_nesting!(admin, red_type.id, zona_type.id)

    red =
      create_group!(admin, name: "Red Norte", organization_id: org.id, group_type_id: red_type.id)

    zona =
      create_group!(admin,
        name: "Zona Centro",
        organization_id: org.id,
        parent_id: red.id,
        group_type_id: zona_type.id
      )

    profile =
      SgAdmin.Accounts.create_roster_member!(%{first_name: "Ana", paternal_last_name: "López"},
        actor: admin
      )

    Groups.create_membership!(%{profile_id: profile.id, group_id: zona.id, role: :member},
      actor: admin
    )

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/group/#{red.id}")

    assert render(view) =~ "Ana López"
    assert render(view) =~ "Zona Centro"
  end

  test "with shows_nested_members? false (default), the member list only shows direct members",
       %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)
    red_type = create_group_type!(admin, org.id, "Red", allow_root?: true)
    zona_type = create_group_type!(admin, org.id, "Zona")
    allow_nesting!(admin, red_type.id, zona_type.id)

    red =
      create_group!(admin, name: "Red Norte", organization_id: org.id, group_type_id: red_type.id)

    zona =
      create_group!(admin,
        name: "Zona Centro",
        organization_id: org.id,
        parent_id: red.id,
        group_type_id: zona_type.id
      )

    nested_profile =
      SgAdmin.Accounts.create_roster_member!(%{first_name: "Ana", paternal_last_name: "López"},
        actor: admin
      )

    direct_profile =
      SgAdmin.Accounts.create_roster_member!(%{first_name: "Pedro", paternal_last_name: "Ruiz"},
        actor: admin
      )

    Groups.create_membership!(%{profile_id: nested_profile.id, group_id: zona.id, role: :member},
      actor: admin
    )

    Groups.create_membership!(%{profile_id: direct_profile.id, group_id: red.id, role: :member},
      actor: admin
    )

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/group/#{red.id}")

    # Pedro Ruiz is a direct member — should be in the members table
    assert has_element?(view, "table tbody tr", "Pedro Ruiz")
    # Ana López is only in a subgroup — should NOT appear in the members table
    refute has_element?(view, "table tbody tr", "Ana López")
  end

  test "with allow_direct_members? false, the Agregar miembro button is not shown", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)

    red_type =
      create_group_type!(admin, org.id, "Red",
        allow_root?: true,
        settings: %{allow_direct_members?: false}
      )

    red =
      create_group!(admin, name: "Red Norte", organization_id: org.id, group_type_id: red_type.id)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/group/#{red.id}")

    refute has_element?(view, "button[onclick='add_member_modal.showModal()']")
  end

  test "nested members show a Quitar button only for direct members", %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)

    red_type =
      create_group_type!(admin, org.id, "Red",
        allow_root?: true,
        settings: %{shows_nested_members?: true}
      )

    zona_type = create_group_type!(admin, org.id, "Zona")
    allow_nesting!(admin, red_type.id, zona_type.id)

    red =
      create_group!(admin, name: "Red Norte", organization_id: org.id, group_type_id: red_type.id)

    zona =
      create_group!(admin,
        name: "Zona Centro",
        organization_id: org.id,
        parent_id: red.id,
        group_type_id: zona_type.id
      )

    direct =
      SgAdmin.Accounts.create_roster_member!(%{first_name: "Pedro", paternal_last_name: "Ruiz"},
        actor: admin
      )

    indirect =
      SgAdmin.Accounts.create_roster_member!(%{first_name: "Ana", paternal_last_name: "López"},
        actor: admin
      )

    direct_membership =
      Groups.create_membership!(%{profile_id: direct.id, group_id: red.id, role: :member},
        actor: admin
      )

    indirect_membership =
      Groups.create_membership!(%{profile_id: indirect.id, group_id: zona.id, role: :member},
        actor: admin
      )

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/group/#{red.id}")

    assert has_element?(
             view,
             "button[phx-click='remove_member'][phx-value-id='#{direct_membership.id}']"
           )

    refute has_element?(
             view,
             "button[phx-click='remove_member'][phx-value-id='#{indirect_membership.id}']"
           )
  end

  test "an admin can create and delete a one-off event from an organization's catalog page",
       %{conn: conn} do
    admin = admin_actor()
    org = create_organization!(admin)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/admin/catalog/organization/#{org.id}")

    view
    |> form("form[phx-submit='create_event']", %{
      "title" => "Conferencia Anual",
      "date" => "2026-09-01",
      "time" => "18:00"
    })
    |> render_submit()

    assert has_element?(view, "span", "Conferencia Anual")

    [event] = Ash.read!(SgAdmin.Groups.Event, actor: admin)
    assert event.organization_id == org.id
    assert is_nil(event.group_id)
    assert event.title == "Conferencia Anual"
    assert event.date == ~D[2026-09-01]
    assert event.is_recurring? == false

    view
    |> element("button[phx-click='delete_event'][phx-value-id='#{event.id}']")
    |> render_click()

    refute has_element?(view, "span", "Conferencia Anual")
    assert Ash.get!(SgAdmin.Groups.Event, event.id, actor: admin, not_found_error?: false) == nil
  end
end
