defmodule SgAdmin.Groups.NetworkPeopleTest do
  @moduledoc """
  Regression: the six-week pulse must count attendance from
  **organization-scoped** events, whose shared `Meeting` has `group_id: nil`
  and carries the convening group on the source `MeetingAttendanceGroup`.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}

  alias SgAdmin.Groups.{
    Event,
    Group,
    GroupType,
    Meeting,
    MeetingAttendanceGroup,
    Membership,
    NetworkPeople,
    Organization
  }

  defp admin do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  test "pulse counts attendance from an organization-scoped event" do
    actor = admin()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
      |> Ash.create!()

    type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Grupo", organization_id: org.id, allow_root?: true},
        actor: actor
      )
      |> Ash.create!()

    group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Los Olivos", organization_id: org.id, group_type_id: type.id},
        actor: actor
      )
      |> Ash.create!()

    user = Ash.Seed.seed!(User, %{email: "ana-#{System.unique_integer()}@example.com"})
    ana = Ash.Seed.seed!(Profile, %{name: "Ana", user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(:create, %{profile_id: ana.id, group_id: group.id}, actor: actor)
    |> Ash.create!()

    # organization-scoped event: no group_id
    event =
      Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          organization_id: org.id,
          title: "Culto",
          is_recurring?: true,
          weekday: 7,
          tracks_attendance?: true,
          reporting_group_type_id: type.id
        },
        actor: actor
      )
      |> Ash.create!()

    week = Date.beginning_of_week(SgAdmin.LocalDate.today())

    meeting =
      Meeting
      |> Ash.Changeset.for_create(
        :create,
        %{event_id: event.id, organization_id: org.id, week_date: week},
        actor: actor
      )
      |> Ash.create!()

    assert is_nil(meeting.group_id)

    MeetingAttendanceGroup
    |> Ash.Changeset.for_create(:create, %{meeting_id: meeting.id, group_id: group.id},
      actor: actor
    )
    |> Ash.create!()

    SgAdmin.Groups.Attendance
    |> Ash.Query.filter(meeting_id == ^meeting.id and profile_id == ^ana.id)
    |> Ash.read_one!(actor: actor)
    |> Ash.Changeset.for_update(:set_status, %{status: :present}, actor: actor)
    |> Ash.update!()

    pulse = NetworkPeople.pulse(ana.id, actor)

    assert pulse.percent == 100
    assert List.last(pulse.strip) == :present
  end
end
