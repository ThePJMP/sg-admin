defmodule SgAdminWeb.AttendanceEntryLiveTest do
  @moduledoc """
  `/attendance` resolves a capturable group in the leader's subtree and
  redirects into `AttendanceLive`; shows a notice when there's nothing.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Event, Group, GroupType, Membership, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp leader_of(group) do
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

  defp group_with_event do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Grupo", organization_id: org.id, allow_root?: true},
        actor: admin
      )
      |> Ash.create!()

    group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Los Olivos", organization_id: org.id, group_type_id: type.id},
        actor: admin
      )
      |> Ash.create!()

    event =
      Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          group_id: group.id,
          title: "Culto",
          is_recurring?: true,
          weekday: 7,
          tracks_attendance?: true,
          reporting_group_type_id: type.id
        },
        actor: admin
      )
      |> Ash.create!()

    {group, event}
  end

  test "redirects to the group's capture screen", %{conn: conn} do
    {group, event} = group_with_event()
    leader = leader_of(group)

    assert {:error, {:live_redirect, %{to: to}}} =
             conn |> log_in_user(leader) |> live(~p"/attendance")

    assert to == "/groups/#{group.id}/attendance?event_id=#{event.id}"
  end

  test "lists the groups instead of picking one when the leader has several", %{conn: conn} do
    {group, _event} = group_with_event()
    {other, _event} = group_with_event()
    leader = leader_of(group)

    admin = admin_actor()

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: other.id, profile_id: Ash.load!(leader, :profile).profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/attendance")

    assert has_element?(view, "#attendance-targets a", group.name)
    assert has_element?(view, "#attendance-targets a", other.name)
  end

  test "shows a notice when the leader has nothing to capture", %{conn: conn} do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Grupo", organization_id: org.id, allow_root?: true},
        actor: admin
      )
      |> Ash.create!()

    group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Sin evento", organization_id: org.id, group_type_id: type.id},
        actor: admin
      )
      |> Ash.create!()

    leader = leader_of(group)

    {:ok, _view, html} = conn |> log_in_user(leader) |> live(~p"/attendance")
    assert html =~ "Ningún grupo de tu red"
  end
end
