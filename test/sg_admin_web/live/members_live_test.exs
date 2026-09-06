defmodule SgAdminWeb.MembersLiveTest do
  @moduledoc """
  Covers the activity membership roster flow: adding an existing profile as
  a member, toggling leader role and active status, and confirms the
  existing hierarchy policies are enforced from the LiveView, not just
  bypassed.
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

  defp create_profile!(name \\ "Miembro") do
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

  test "a group leader can add a member, make them leader, and deactivate them", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    leader = leader_actor(group)
    profile = create_profile!("Ana Pérez")

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/members")

    view
    |> form("form[phx-submit='create']", %{"profile_id" => profile.id})
    |> render_submit()

    assert has_element?(view, "span", "Ana Pérez")

    [membership] =
      Membership
      |> Ash.Query.filter(profile_id == ^profile.id)
      |> Ash.read!(actor: admin)

    view
    |> element("button[phx-click='toggle_role'][phx-value-id='#{membership.id}']")
    |> render_click()

    updated = Ash.get!(Membership, membership.id, actor: admin)
    assert updated.role == :leader

    view
    |> element("button[phx-click='toggle_active'][phx-value-id='#{membership.id}']")
    |> render_click()

    updated = Ash.get!(Membership, membership.id, actor: admin)
    refute updated.active

    assert has_element?(view, "span.line-through", "Ana Pérez")
  end

  test "a group leader can add a brand-new person without an existing profile", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    leader = leader_actor(group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/members")

    view
    |> element("button", "Nueva persona")
    |> render_click()

    view
    |> form("form[phx-submit='create']", %{
      "new_first_name" => "Persona",
      "new_paternal_last_name" => "Nueva"
    })
    |> render_submit()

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

    view
    |> form("form[phx-submit='create']", %{"profile_id" => profile.id})
    |> render_submit()

    assert render(view) =~ "pendiente de aprobación"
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

    leader_view
    |> form("form[phx-submit='create']", %{"profile_id" => profile.id})
    |> render_submit()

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

    leader_view
    |> form("form[phx-submit='create']", %{"profile_id" => profile.id})
    |> render_submit()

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
end
