defmodule SgAdminWeb.MembersLiveTest do
  @moduledoc """
  Covers the group members CRUD flow per PLAN.md step 5 (add, edit, mark
  inactive) and confirms the existing hierarchy policies are enforced from
  the LiveView, not just bypassed.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  import ExUnit.CaptureLog

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Activity, GroupLeader, Member, Network, Organization, Zone}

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

    network =
      Network
      |> Ash.Changeset.for_create(:create, %{name: "Red Norte", organization_id: org.id}, actor: actor)
      |> Ash.create!()

    zone =
      Zone
      |> Ash.Changeset.for_create(:create, %{name: "Zona 1", network_id: network.id},
        actor: actor
      )
      |> Ash.create!()

    Activity
    |> Ash.Changeset.for_create(:create, %{name: name, zone_id: zone.id}, actor: actor)
    |> Ash.create!()
  end

  defp create_member!(actor, group, opts) do
    attrs = Map.merge(%{name: "Miembro", activity_id: group.id}, Map.new(opts))

    Member
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  defp leader_actor(group) do
    admin = admin_actor()
    user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Lider", user_id: user.id})

    GroupLeader
    |> Ash.Changeset.for_create(:create, %{activity_id: group.id, profile_id: profile.id},
      actor: admin
    )
    |> Ash.create!()

    user
  end

  test "a group leader can add, edit, and deactivate a member", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    leader = leader_actor(group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/members")

    view
    |> form("#new-member-form", new_member: %{name: "Ana Pérez", phone: "", email: ""})
    |> render_submit()

    assert has_element?(view, "span", "Ana Pérez")

    [member] = Member |> Ash.read!(actor: admin)

    view
    |> element("button[phx-click='edit'][phx-value-id='#{member.id}']")
    |> render_click()

    view
    |> form("#edit-member-form", edit_member: %{name: "Ana P. Editado"})
    |> render_submit()

    assert has_element?(view, "span", "Ana P. Editado")
    refute has_element?(view, "#edit-member-form")

    view
    |> element("button[phx-click='toggle_active'][phx-value-id='#{member.id}']")
    |> render_click()

    updated = Ash.get!(Member, member.id, actor: admin)
    refute updated.active

    assert has_element?(view, "span.line-through", "Ana P. Editado")
  end

  test "a leader of a different group cannot edit another group's members", %{conn: conn} do
    admin = admin_actor()
    group_a = create_group!(admin, "Grupo A")
    group_b = create_group!(admin, "Grupo B")
    member_b = create_member!(admin, group_b, name: "Miembro B")
    leader_a = leader_actor(group_a)

    # Reads are open to any authenticated actor (per Meeting/Member/Group
    # `action_type(:read)` policies) — only writes are hierarchy-scoped —
    # so leader_a can see group_b's roster from its members page...
    {:ok, view, _html} =
      conn
      |> log_in_user(leader_a)
      |> live(~p"/groups/#{group_b.id}/members")

    assert has_element?(view, "span", member_b.name)

    # ...but cannot toggle another group's member, since Member's
    # [:update, :destroy] policy requires ActorManagesVia the group's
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
