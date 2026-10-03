defmodule SgAdmin.Groups.PersonAttendanceTest do
  @moduledoc """
  Per-event six-week attendance for a person (never blended): the reference
  event, the per-event streaks, and the divergence flag when they've fallen
  off one event but stayed active in another.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}

  alias SgAdmin.Groups.{
    Event,
    Group,
    GroupType,
    Meeting,
    Membership,
    Organization,
    PersonAttendance
  }

  defp admin do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp weeks do
    base = Date.beginning_of_week(Date.add(SgAdmin.LocalDate.today(), -7))
    for i <- 3..0//-1, do: Date.add(base, -7 * i)
  end

  defp history!(actor, group, event, profile, statuses) do
    weeks()
    |> Enum.zip(statuses)
    |> Enum.each(fn {week, status} ->
      m =
        Meeting
        |> Ash.Changeset.for_create(
          :create,
          %{group_id: group.id, event_id: event.id, week_date: week},
          actor: actor
        )
        |> Ash.create!()

      if status do
        SgAdmin.Groups.Attendance
        |> Ash.Query.filter(meeting_id == ^m.id and profile_id == ^profile.id)
        |> Ash.read_one!(actor: actor)
        |> Ash.Changeset.for_update(:set_status, %{status: status}, actor: actor)
        |> Ash.update!()
      end
    end)
  end

  test "flags divergence: fell off one event, still active in another" do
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

    service = event!(actor, group, type, "Culto", 7)
    house = event!(actor, group, type, "Reunión de casa", 3)

    history!(actor, group, service, ana, [:present, :absent, :absent, :absent])
    history!(actor, group, house, ana, [:present, :present, :present, :present])

    result = PersonAttendance.by_event(ana.id, actor)

    assert length(result.events) == 2
    assert result.divergence
    assert result.divergence.dropped |> Enum.map(& &1.event.title) == ["Culto"]
    assert result.divergence.kept |> Enum.map(& &1.event.title) == ["Reunión de casa"]

    service_entry = Enum.find(result.events, &(&1.event.title == "Culto"))
    assert service_entry.streak == 3
    assert service_entry.percent == 25
  end

  defp event!(actor, group, type, title, weekday) do
    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        group_id: group.id,
        title: title,
        is_recurring?: true,
        weekday: weekday,
        tracks_attendance?: true,
        reporting_group_type_id: type.id
      },
      actor: actor
    )
    |> Ash.create!()
  end
end
