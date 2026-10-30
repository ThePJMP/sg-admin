defmodule SgAdminWeb.MembersLiveTest do
  @moduledoc """
  Covers the group roster flow: searching and adding an existing profile as
  a member, creating a brand-new person, changing role, removing (with
  confirm) and reactivating someone, and confirms the existing hierarchy
  policies are enforced from the LiveView, not just bypassed.
  """
  use SgAdminWeb.ConnCase, async: true
  require Ash.Query

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, GroupType, Membership, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp create_group!(actor, name \\ "Grupo A") do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
      |> Ash.create!()

    Group
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org.id, parent_id: nil},
      actor: actor
    )
    |> Ash.create!()
  end

  defp create_profile!(name) do
    user = Ash.Seed.seed!(User, %{email: "profile-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})
  end

  defp create_member!(actor, group, opts) do
    opts = Map.new(opts)
    name = Map.get(opts, :name, "Miembro")
    profile = create_profile!(name)

    attrs =
      %{profile_id: profile.id, group_id: group.id}
      |> Map.merge(Map.delete(opts, :name))

    membership =
      Membership
      |> Ash.Changeset.for_create(:create, attrs, actor: actor)
      |> Ash.create!()

    %{membership | profile: profile}
  end

  defp leader_actor(group) do
    admin = admin_actor()
    user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Lider", user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, profile_id: profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    user
  end

  # Types the name into the search box, then picks the (only) matching
  # unselected result row, mirroring what a person clicking through the
  # "Añadir personas" modal would do.
  defp search_and_select(view, name) do
    view
    |> form("#add-search-form", %{"q" => name})
    |> render_change()

    view
    |> element("button[phx-click='toggle_add_select']", name)
    |> render_click()
  end

  test "?add=1 opens the add-people modal straight away (Asistencia's «Añadir persona»)", %{
    conn: conn
  } do
    group = create_group!(admin_actor())
    leader = leader_actor(group)

    {:ok, view, _html} =
      conn |> log_in_user(leader) |> live(~p"/groups/#{group.id}/members?add=1")

    assert has_element?(view, "[role=dialog][aria-modal=true]")

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/groups/#{group.id}/members")
    refute has_element?(view, "[role=dialog]")
  end

  test "a leader can open the add-people modal, search, and add an existing profile", %{
    conn: conn
  } do
    admin = admin_actor()
    group = create_group!(admin)
    leader = leader_actor(group)
    profile = create_profile!("Ana Pérez")

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/members")

    view |> element("button", "Añadir personas") |> render_click()
    search_and_select(view, "Ana Pérez")
    view |> element("button[phx-click='confirm_add']") |> render_click()

    assert has_element?(view, "span", "Ana Pérez")

    [membership] =
      Membership
      |> Ash.Query.filter(profile_id == ^profile.id)
      |> Ash.read!(actor: admin)

    assert membership.group_id == group.id
    assert membership.kind == :member
  end

  test "a leader can add someone as a guest from the modal", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    leader = leader_actor(group)
    profile = create_profile!("Beto Invitado")

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/members")

    view |> element("button", "Añadir personas") |> render_click()
    view |> element("button[phx-click='set_add_kind'][phx-value-kind='guest']") |> render_click()
    search_and_select(view, "Beto Invitado")
    view |> element("button[phx-click='confirm_add']") |> render_click()

    assert has_element?(view, "span.badge-info", "invitado")

    [membership] =
      Membership
      |> Ash.Query.filter(profile_id == ^profile.id)
      |> Ash.read!(actor: admin)

    assert membership.kind == :guest

    assert has_element?(
             view,
             "button[phx-click='convert_to_member'][phx-value-id='#{membership.id}']"
           )
  end

  test "a leader can change role, remove (with confirm), and reactivate a member", %{
    conn: conn
  } do
    admin = admin_actor()
    group = create_group!(admin)
    leader = leader_actor(group)
    member = create_member!(admin, group, name: "Ana Pérez", role: :member)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/members")

    view
    |> element("form[phx-change='set_role'][phx-value-id='#{member.id}']")
    |> render_change(%{"role" => "leader"})

    updated = Ash.get!(Membership, member.id, actor: admin)
    assert updated.role == :leader

    # "Sacar" asks for confirmation before actually deactivating.
    view
    |> element("button[phx-click='ask_remove'][phx-value-id='#{member.id}']")
    |> render_click()

    assert has_element?(view, "span", "¿Sacar del grupo?")

    view
    |> element("button[phx-click='do_remove'][phx-value-id='#{member.id}']")
    |> render_click()

    updated = Ash.get!(Membership, member.id, actor: admin)
    refute updated.active

    view
    |> element("button[phx-click='reactivate'][phx-value-id='#{member.id}']")
    |> render_click()

    updated = Ash.get!(Membership, member.id, actor: admin)
    assert updated.active
  end

  test "a group leader can add a brand-new person without an existing profile", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    leader = leader_actor(group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/members")

    view |> element("button", "Añadir personas") |> render_click()

    view
    |> form("#add-search-form", %{"q" => "Persona Nueva"})
    |> render_change()

    view |> element("button[phx-click='add_create_new']") |> render_click()
    view |> element("button[phx-click='confirm_add']") |> render_click()

    assert has_element?(view, "span", "Persona Nueva")

    [profile] =
      Profile
      |> Ash.Query.filter(name == "Persona Nueva")
      |> Ash.read!(actor: admin)

    assert profile.user_id == nil

    [membership] =
      Membership
      |> Ash.Query.filter(profile_id == ^profile.id)
      |> Ash.read!(actor: admin)

    assert membership.group_id == group.id
    assert membership.role == :member
  end

  test "a leader of a different group cannot see or edit another group's members", %{conn: conn} do
    admin = admin_actor()
    group_a = create_group!(admin, "Grupo A")
    group_b = create_group!(admin, "Grupo B")
    member_b = create_member!(admin, group_b, name: "Miembro B")
    leader_a = leader_actor(group_a)

    # Membership reads are scoped to managed groups — leader_a cannot see
    # group_b's roster even when navigating to its members page.
    {:ok, view, _html} =
      conn
      |> log_in_user(leader_a)
      |> live(~p"/groups/#{group_b.id}/members")

    refute has_element?(view, "span", member_b.profile.name)

    # Writes are also forbidden by ActorManagesGroupRecursively.
    assert {:error, _} =
             SgAdmin.Groups.update_membership(member_b, %{active: false}, actor: leader_a)
  end

  # Builds a two-level hierarchy (`ancestor` > `group`) where `group`'s type
  # requires approval for memberships created by the group's own leader —
  # see `MembershipApprovalTest` for the underlying domain-level coverage.
  # This just exercises that same behavior through the LiveView.
  defp build_requires_approval_hierarchy! do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: admin)
      |> Ash.create!()

    ancestor =
      Group
      |> Ash.Changeset.for_create(:create, %{name: "Zona", organization_id: org.id}, actor: admin)
      |> Ash.create!()

    group_type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Celula #{System.unique_integer()}",
          organization_id: org.id,
          settings: %{member_creation_mode: :requires_approval}
        },
        actor: admin
      )
      |> Ash.create!()

    group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Celula",
          organization_id: org.id,
          parent_id: ancestor.id,
          group_type_id: group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    %{
      admin: admin,
      group: group,
      ancestor_leader: leader_actor(ancestor),
      group_leader: leader_actor(group)
    }
  end

  test "a group leader's suggested member starts pending and cannot be self-approved from the UI",
       %{conn: conn} do
    %{admin: admin, group: group, group_leader: leader} = build_requires_approval_hierarchy!()
    profile = create_profile!("Nuevo Miembro")

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/members")

    view |> element("button", "Añadir personas") |> render_click()
    search_and_select(view, "Nuevo Miembro")
    view |> element("button[phx-click='confirm_add']") |> render_click()

    assert has_element?(view, "span.badge", "pendiente")
    refute has_element?(view, "button[phx-click='approve']")
    refute has_element?(view, "button[phx-click='reject']")

    [membership] =
      Membership
      |> Ash.Query.filter(profile_id == ^profile.id)
      |> Ash.read!(actor: admin)

    assert membership.approval_status == :pending
  end

  test "an ancestor's leader can approve a pending suggestion from the UI", %{conn: conn} do
    %{admin: admin, group: group, group_leader: group_leader, ancestor_leader: ancestor_leader} =
      build_requires_approval_hierarchy!()

    profile = create_profile!("Nuevo Miembro")

    {:ok, leader_view, _html} =
      conn
      |> log_in_user(group_leader)
      |> live(~p"/groups/#{group.id}/members")

    leader_view |> element("button", "Añadir personas") |> render_click()
    search_and_select(leader_view, "Nuevo Miembro")
    leader_view |> element("button[phx-click='confirm_add']") |> render_click()

    [membership] =
      Membership
      |> Ash.Query.filter(profile_id == ^profile.id)
      |> Ash.read!(actor: admin)

    {:ok, view, _html} =
      conn
      |> log_in_user(ancestor_leader)
      |> live(~p"/groups/#{group.id}/members")

    assert has_element?(view, "button[phx-click='approve'][phx-value-id='#{membership.id}']")

    view
    |> element("button[phx-click='approve'][phx-value-id='#{membership.id}']")
    |> render_click()

    updated = Ash.get!(Membership, membership.id, actor: admin)
    assert updated.approval_status == :approved
    refute has_element?(view, "span.badge", "pendiente")
  end

  test "an ancestor's leader can reject a pending suggestion from the UI", %{conn: conn} do
    %{admin: admin, group: group, group_leader: group_leader, ancestor_leader: ancestor_leader} =
      build_requires_approval_hierarchy!()

    profile = create_profile!("Nuevo Miembro")

    {:ok, leader_view, _html} =
      conn
      |> log_in_user(group_leader)
      |> live(~p"/groups/#{group.id}/members")

    leader_view |> element("button", "Añadir personas") |> render_click()
    search_and_select(leader_view, "Nuevo Miembro")
    leader_view |> element("button[phx-click='confirm_add']") |> render_click()

    [membership] =
      Membership
      |> Ash.Query.filter(profile_id == ^profile.id)
      |> Ash.read!(actor: admin)

    {:ok, view, _html} =
      conn
      |> log_in_user(ancestor_leader)
      |> live(~p"/groups/#{group.id}/members")

    view
    |> element("button[phx-click='reject'][phx-value-id='#{membership.id}']")
    |> render_click()

    updated = Ash.get!(Membership, membership.id, actor: admin)
    assert updated.approval_status == :rejected
    assert has_element?(view, "span.badge", "rechazado")
  end

  test "a leader of more than one group sees the group switcher with a link to each", %{
    conn: conn
  } do
    admin = admin_actor()
    group_a = create_group!(admin, "Grupo A")
    group_b = create_group!(admin, "Grupo B")
    leader = leader_actor(group_a)

    # Same leader also leads group_b directly.
    leader_profile =
      Membership
      |> Ash.Query.filter(group_id == ^group_a.id and role == :leader)
      |> Ash.Query.load(:profile)
      |> Ash.read!(actor: admin)
      |> List.first()
      |> Map.get(:profile)

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group_b.id, profile_id: leader_profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group_a.id}/members")

    assert has_element?(
             view,
             "#group-switcher a[href='/groups/#{group_b.id}/members']",
             "Grupo B"
           )
  end

  test "an ancestor's leader sees the sub-group they're viewing (and its siblings) in the switcher, without leading it directly",
       %{conn: conn} do
    admin = admin_actor()
    network = create_group!(admin, "Red Norte")
    leader = leader_actor(network)

    sub_group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Los Olivos", organization_id: network.organization_id, parent_id: network.id},
        actor: admin
      )
      |> Ash.create!()

    sibling =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Los Robles", organization_id: network.organization_id, parent_id: network.id},
        actor: admin
      )
      |> Ash.create!()

    # `leader` manages `sub_group` only recursively, through `network` —
    # not as a direct :leader/:sub_leader/:coordinator membership on it.
    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{sub_group.id}/members")

    assert has_element?(view, "#group-switcher", "Los Olivos")

    assert has_element?(
             view,
             "#group-switcher a[href='/groups/#{sibling.id}/members']",
             "Los Robles"
           )
  end
end
