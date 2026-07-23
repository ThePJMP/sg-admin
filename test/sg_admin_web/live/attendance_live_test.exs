defmodule SgAdminWeb.AttendanceLiveTest do
  @moduledoc """
  Covers the main prototype flow per PLAN.md: a group leader takes
  attendance for the current week's meeting.
  """
  use SgAdminWeb.ConnCase, async: true
  require Ash.Query

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Activity, Membership, Network, Organization, Zone}

  defp admin_actor do
    user = Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: user.id})
    user
  end

  defp create_group!(actor) do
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
    |> Ash.Changeset.for_create(:create, %{name: "Grupo A", zone_id: zone.id}, actor: actor)
    |> Ash.create!()
  end

  defp create_member!(actor, group, opts \\ []) do
    user = Ash.Seed.seed!(User, %{email: "member-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Miembro", user_id: user.id})

    attrs =
      Map.merge(%{profile_id: profile.id, activity_id: group.id}, Map.new(opts))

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
      %{activity_id: group.id, profile_id: profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    user
  end

  test "a group leader can take attendance for the current week", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    member = create_member!(admin, group)
    leader = leader_actor(group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/attendance")

    assert has_element?(view, "span", member.profile.name)

    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(membership_id == ^member.id)
      |> Ash.read!(actor: admin)

    assert attendance.status == :unmarked

    view
    |> element("button[phx-value-id='#{attendance.id}'][phx-value-status='present']")
    |> render_click()

    updated =
      SgAdmin.Groups.Attendance
      |> Ash.get!(attendance.id, actor: admin)

    assert updated.status == :present

    view
    |> element("#visitor_count")
    |> render_blur(%{"visitor_count" => "3"})

    meeting = SgAdmin.Groups.Meeting |> Ash.get!(attendance.meeting_id, actor: admin)
    assert meeting.visitor_count == 3
  end

  test "a group leader can mark a member justified and record the absence reason", %{
    conn: conn
  } do
    admin = admin_actor()
    group = create_group!(admin)
    member = create_member!(admin, group)
    leader = leader_actor(group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/attendance")

    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(membership_id == ^member.id)
      |> Ash.read!(actor: admin)

    view
    |> element("button[phx-value-id='#{attendance.id}'][phx-value-status='justified']")
    |> render_click()

    view
    |> element("select[phx-value-id='#{attendance.id}']")
    |> render_change(%{"id" => attendance.id, "absence_reason" => "illness"})

    updated = SgAdmin.Groups.Attendance |> Ash.get!(attendance.id, actor: admin)
    assert updated.status == :justified
    assert updated.absence_reason == :illness

    view
    |> element("select[phx-value-id='#{attendance.id}']")
    |> render_change(%{"id" => attendance.id, "absence_reason" => "other"})

    view
    |> element("input[phx-value-id='#{attendance.id}'][name='absence_reason_note']")
    |> render_blur(%{"absence_reason_note" => "Se mudó de ciudad"})

    updated = SgAdmin.Groups.Attendance |> Ash.get!(attendance.id, actor: admin)
    assert updated.absence_reason == :other
    assert updated.absence_reason_note == "Se mudó de ciudad"
  end

  test "a leader with no groups sees an empty state on the home page", %{conn: conn} do
    user = Ash.Seed.seed!(User, %{email: "noleader-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Sin Grupo", user_id: user.id})

    {:ok, _view, html} =
      conn
      |> log_in_user(user)
      |> live(~p"/")

    assert html =~ "No lideras ningún grupo"
  end
end
