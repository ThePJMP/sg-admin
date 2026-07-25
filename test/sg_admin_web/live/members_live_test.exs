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
  import ExUnit.CaptureLog

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, Membership, Organization}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp create_group!(actor, name \\ "Grupo A") do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
      |> Ash.create!()

    Group
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org.id, parent_id: nil}, actor: actor)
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
    |> Ash.Changeset.for_create(:create,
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
    |> form("form[phx-submit='create']", %{"new_name" => "Persona Nueva"})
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

  test "a leader of a different group cannot edit another group's members", %{conn: conn} do
    admin = admin_actor()
    group_a = create_group!(admin, "Grupo A")
    group_b = create_group!(admin, "Grupo B")
    member_b = create_member!(admin, group_b, name: "Miembro B")
    leader_a = leader_actor(group_a)

    # Reads are open to any authenticated actor (per Meeting/Membership/Activity
    # `action_type(:read)` policies) — only writes are hierarchy-scoped —
    # so leader_a can see group_b's roster from its members page...
    {:ok, view, _html} =
      conn
      |> log_in_user(leader_a)
      |> live(~p"/groups/#{group_b.id}/members")

    assert has_element?(view, "span", member_b.profile.name)

    # ...but cannot toggle another group's member, since Membership's
    # [:update, :destroy] policy requires ActorManagesVia the activity's
    # leaders/zone/network hierarchy. The LiveView process crashes on the
    # Forbidden error, which surfaces to the test as a logged EXIT rather
    # than a raise in the test process itself.
    Process.flag(:trap_exit, true)

    log =
      capture_log(fn ->
        catch_exit(
          view
          |> element("button[phx-click='toggle_active'][phx-value-id='#{member_b.id}']")
          |> render_click()
        )
      end)

    assert log =~ "Ash.Error.Forbidden"
  end
end
