defmodule SgAdminWeb.AlertCountBadgeTest do
  @moduledoc """
  The "Alertas" pill in both navs. Not `async`: it flips
  `:load_nav_alert_count?` (off in `config/test.exs` because the async count
  would otherwise query after another test's sandbox connection is gone).
  """
  use SgAdminWeb.ConnCase, async: false
  require Ash.Query

  import Phoenix.LiveViewTest
  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups.{Attendance, Event, GroupType, Meeting}
  alias SgAdminWeb.AlertCountBadge

  setup do
    Application.put_env(:sg_admin, :load_nav_alert_count?, true)
    on_exit(fn -> Application.put_env(:sg_admin, :load_nav_alert_count?, false) end)
  end

  defp disconnecting_setup do
    admin = admin_actor()
    org = create_organization!(admin)

    type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Grupo", organization_id: org.id, allow_root?: true},
        actor: admin
      )
      |> Ash.create!()

    group =
      SgAdmin.Groups.Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Los Olivos", organization_id: org.id, group_type_id: type.id},
        actor: admin
      )
      |> Ash.create!()

    {leader, _} = leader_of!(admin, group)

    ana =
      Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Ana"})

    add_member!(admin, group, ana)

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

    base = Date.beginning_of_week(Date.add(SgAdmin.LocalDate.today(), -7))

    for {status, i} <- Enum.with_index([:present, :absent, :absent, :absent]) do
      meeting =
        Meeting
        |> Ash.Changeset.for_create(
          :create,
          %{group_id: group.id, event_id: event.id, week_date: Date.add(base, -7 * (3 - i))},
          actor: admin
        )
        |> Ash.create!()

      Attendance
      |> Ash.Query.filter(meeting_id == ^meeting.id and profile_id == ^ana.id)
      |> Ash.read_one!(actor: admin)
      |> Ash.Changeset.for_update(:set_status, %{status: status}, actor: admin)
      |> Ash.update!()
    end

    %{admin: admin, leader: leader}
  end

  test "count/1 counts the people flagged under the groups a profile leads" do
    %{leader: leader, admin: admin} = disconnecting_setup()

    assert AlertCountBadge.count(ActorProfile.id(leader)) == 1
    assert AlertCountBadge.count(ActorProfile.id(admin)) == 0
    assert AlertCountBadge.count(nil) == 0
  end

  test "count/1 stops counting someone once an absence case is open for them" do
    %{leader: leader, admin: admin} = disconnecting_setup()
    org = SgAdmin.Groups.list_organizations!(authorize?: false) |> List.first()
    %{track: track} = track!(admin, org.id)
    SgAdmin.FollowUp.set_absence_followup!(track, actor: admin)

    ana = Ash.read!(SgAdmin.Accounts.Profile, authorize?: false) |> Enum.find(&(&1.name == "Ana"))
    open_case!(admin, track, ana, %{})

    assert AlertCountBadge.count(ActorProfile.id(leader)) == 0
  end

  test "both navs show the pill for the leader and none for someone with no alerts", %{
    conn: conn
  } do
    %{leader: leader, admin: admin} = disconnecting_setup()

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/people")
    render_async(view)

    assert has_element?(view, "#alert-count-sidebar span[aria-label='1 alertas']", "1")
    assert has_element?(view, "#alert-count-bottom span[aria-label='1 alertas']", "1")

    {:ok, view, _html} = build_conn() |> log_in_user(admin) |> live(~p"/people")
    render_async(view)

    refute has_element?(view, "#alert-count-sidebar span[aria-label]")
    refute has_element?(view, "#alert-count-bottom span[aria-label]")
  end
end
