defmodule SgAdminWeb.PeopleLiveTest do
  @moduledoc """
  Covers the Personas directory (PLAN.md Etapa 7): the leader's subtree is
  listed, search narrows by name, and "En riesgo" shows only the streak-alert
  set.
  """
  use SgAdminWeb.ConnCase, async: true
  require Ash.Query

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Event, Group, GroupType, Meeting, Membership, Organization}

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

  defp type!(actor, org) do
    GroupType
    |> Ash.Changeset.for_create(
      :create,
      %{name: "Grupo", organization_id: org.id, allow_root?: true},
      actor: actor
    )
    |> Ash.create!()
  end

  defp group!(actor, org, type) do
    Group
    |> Ash.Changeset.for_create(
      :create,
      %{name: "Los Olivos", organization_id: org.id, group_type_id: type.id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp leader_of(group) do
    admin = admin_actor()
    user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Lider Uno", user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, profile_id: profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    user
  end

  defp member!(actor, group, name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(:create, %{profile_id: profile.id, group_id: group.id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp setup_network do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org)
    group = group!(admin, org, type)
    leader = leader_of(group)
    ana = member!(admin, group, "Ana Torres")
    beto = member!(admin, group, "Beto Ruiz")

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

    # Ana: present then three absences -> disconnecting alert.
    base = Date.beginning_of_week(Date.add(SgAdmin.LocalDate.today(), -7))

    for {week, status} <-
          Enum.zip(
            for(i <- 3..0//-1, do: Date.add(base, -7 * i)),
            [:present, :absent, :absent, :absent]
          ) do
      m =
        Meeting
        |> Ash.Changeset.for_create(
          :create,
          %{group_id: group.id, event_id: event.id, week_date: week},
          actor: admin
        )
        |> Ash.create!()

      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(meeting_id == ^m.id and profile_id == ^ana.profile_id)
      |> Ash.read_one!(actor: admin)
      |> Ash.Changeset.for_update(:set_status, %{status: status}, actor: admin)
      |> Ash.update!()
    end

    %{admin: admin, group: group, leader: leader, ana: ana, beto: beto}
  end

  test "lists the subtree and links each row to the profile", %{conn: conn} do
    %{leader: leader, ana: ana} = setup_network()

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/people")

    assert has_element?(view, "a[href='/profiles/#{ana.profile_id}']", "Ana Torres")
    assert has_element?(view, "td", "Beto Ruiz")
  end

  test "a guest reads «Invitado», not «Miembro»", %{conn: conn} do
    %{admin: admin, group: group, leader: leader} = setup_network()

    user = Ash.Seed.seed!(User, %{email: "leo-#{System.unique_integer()}@example.com"})
    leo = Ash.Seed.seed!(Profile, %{name: "Leonel Acosta", user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: leo.id, group_id: group.id, role: :member, kind: :guest},
      actor: admin
    )
    |> Ash.create!()

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/people")

    assert view |> element("tr", "Leonel Acosta") |> render() =~ "Invitado"
    refute view |> element("tr", "Beto Ruiz") |> render() =~ "Invitado"
  end

  test "search narrows by name", %{conn: conn} do
    %{leader: leader} = setup_network()

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/people")

    view |> form("form", %{q: "ana"}) |> render_change()

    assert has_element?(view, "td", "Ana Torres")
    refute has_element?(view, "td", "Beto Ruiz")
  end

  test "the 'Necesitan atención' segment shows only the alert set", %{conn: conn} do
    %{leader: leader} = setup_network()

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/people")

    view |> element("button", "Necesitan atención") |> render_click()

    assert has_element?(view, "td", "Ana Torres")
    refute has_element?(view, "td", "Beto Ruiz")
  end

  test "the follow-up filters live under 'Más' and still filter", %{conn: conn} do
    %{leader: leader} = setup_network()

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/people?filter=unassigned")

    assert has_element?(view, "#people-more-filters summary", "Sin responsable")
    assert has_element?(view, "#people-more-filters button", "Con caso abierto")
  end
end
