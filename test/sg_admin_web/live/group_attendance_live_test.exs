defmodule SgAdminWeb.GroupAttendanceLiveTest do
  @moduledoc """
  Covers `/groups/:id/attendance`'s resolver behavior: own tracked events,
  attachment to a parent's shared event, and the empty state when neither
  applies yet.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Event, Group, GroupType, Membership, Organization}

  defp leader_actor(group_id) do
    user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Líder", user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: profile.id, group_id: group_id, role: :leader},
      authorize?: false
    )
    |> Ash.create!()

    user
  end

  defp create_organization!(name \\ "Test Organization") do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: name}, authorize?: false)
    |> Ash.create!()
  end

  defp create_group_type!(org_id, name, opts \\ []) do
    attrs = %{name: name, organization_id: org_id} |> Map.merge(Map.new(opts))

    GroupType
    |> Ash.Changeset.for_create(:create, attrs, authorize?: false)
    |> Ash.create!()
  end

  defp create_group!(opts) do
    org = Keyword.get_lazy(opts, :organization_id, fn -> create_organization!().id end)

    attrs = %{
      name: Keyword.fetch!(opts, :name),
      organization_id: org,
      parent_id: Keyword.get(opts, :parent_id),
      group_type_id: Keyword.get(opts, :group_type_id)
    }

    Group
    |> Ash.Changeset.for_create(:create, attrs, authorize?: false)
    |> Ash.create!()
  end

  defp create_recurring_tracked_event!(group_id, reporting_group_type_id) do
    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        group_id: group_id,
        is_recurring?: true,
        weekday: Date.utc_today() |> Date.day_of_week(),
        tracks_attendance?: true,
        reporting_group_type_id: reporting_group_type_id
      },
      authorize?: false
    )
    |> Ash.create!()
  end

  test "a subgroup whose parent has a matching event, but no meeting generated yet this week, generates it on demand and redirects",
       %{conn: conn} do
    org = create_organization!()
    subgroup_type = create_group_type!(org.id, "Mentoria")

    parent = create_group!(name: "Culto", organization_id: org.id)
    subgroup = create_group!(name: "Grupo Los Olivos", organization_id: org.id, parent_id: parent.id, group_type_id: subgroup_type.id)

    event = create_recurring_tracked_event!(parent.id, subgroup_type.id)

    leader = leader_actor(subgroup.id)

    assert {:error, {:live_redirect, %{to: to}}} =
             conn
             |> log_in_user(leader)
             |> live(~p"/groups/#{subgroup.id}/attendance")

    assert to == "/events/#{event.id}/attendance?viewing_group_id=#{subgroup.id}"

    assert [%{group_id: attached_id}] =
             Groups.list_meeting_attendance_groups!(actor: leader, query: [filter: [group_id: subgroup.id]])

    assert attached_id == subgroup.id
  end

  test "a subgroup whose type feeds two shared events at once shows a picker instead of erroring",
       %{conn: conn} do
    org = create_organization!()
    subgroup_type = create_group_type!(org.id, "Mentoria")

    parent = create_group!(name: "Culto", organization_id: org.id)

    subgroup =
      create_group!(name: "Grupo Los Olivos", organization_id: org.id, parent_id: parent.id, group_type_id: subgroup_type.id)

    today_weekday = Date.utc_today() |> Date.day_of_week()
    other_weekday = if today_weekday == 7, do: 1, else: today_weekday + 1

    event_a = create_recurring_tracked_event!(parent.id, subgroup_type.id)

    event_b =
      Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          group_id: parent.id,
          is_recurring?: true,
          weekday: other_weekday,
          tracks_attendance?: true,
          reporting_group_type_id: subgroup_type.id
        },
        authorize?: false
      )
      |> Ash.create!()

    leader = leader_actor(subgroup.id)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{subgroup.id}/attendance")

    assert view
           |> element("a[href$='#{event_a.id}/attendance?viewing_group_id=#{subgroup.id}']")
           |> has_element?()

    assert view
           |> element("a[href$='#{event_b.id}/attendance?viewing_group_id=#{subgroup.id}']")
           |> has_element?()

    attached_event_ids =
      Groups.list_meeting_attendance_groups!(
        actor: leader,
        query: [filter: [group_id: subgroup.id]]
      )
      |> Enum.map(& &1.meeting_id)

    assert length(attached_event_ids) == 2
  end

  test "a user with no leadership over the subgroup or its ancestors does not trigger meeting generation",
       %{conn: conn} do
    org = create_organization!()
    subgroup_type = create_group_type!(org.id, "Mentoria")

    parent = create_group!(name: "Culto", organization_id: org.id)
    subgroup = create_group!(name: "Grupo Los Olivos", organization_id: org.id, parent_id: parent.id, group_type_id: subgroup_type.id)

    create_recurring_tracked_event!(parent.id, subgroup_type.id)

    outsider_user = Ash.Seed.seed!(User, %{email: "outsider-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Ajeno", user_id: outsider_user.id})

    {:ok, view, _html} =
      conn
      |> log_in_user(outsider_user)
      |> live(~p"/groups/#{subgroup.id}/attendance")

    assert has_element?(view, "p", "Este grupo todavía no tiene ningún evento con seguimiento de asistencia.")

    assert Groups.list_meeting_attendance_groups!(authorize?: false, query: [filter: [group_id: subgroup.id]]) ==
             []
  end

  test "a subgroup with its own tracked event redirects straight to that event's attendance page",
       %{conn: conn} do
    group = create_group!(name: "Grupo Los Olivos")
    leader = leader_actor(group.id)

    event =
      Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          group_id: group.id,
          is_recurring?: true,
          weekday: Date.utc_today() |> Date.day_of_week(),
          tracks_attendance?: true,
          reporting_group_type_id: create_group_type!(group.organization_id, "Miembros").id
        },
        authorize?: false
      )
      |> Ash.create!()

    assert {:error, {:live_redirect, %{to: to}}} =
             conn
             |> log_in_user(leader)
             |> live(~p"/groups/#{group.id}/attendance")

    assert to == "/events/#{event.id}/attendance"
  end
end
