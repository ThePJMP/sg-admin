defmodule SgAdmin.Groups.SystemHealthTest do
  @moduledoc """
  Covers the admin landing aggregator (`design_handoff_admin` §2, PLAN.md
  Etapa 3): the "Cosas que arreglar" checks and the base counts.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Event, Group, GroupType, Membership, Organization, SystemHealth}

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

  defp type!(actor, org, name) do
    GroupType
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, organization_id: org.id, allow_root?: true},
      actor: actor
    )
    |> Ash.create!()
  end

  defp group!(actor, org, name, type) do
    Group
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, organization_id: org.id, group_type_id: type.id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp roster_member!(actor, group, name, opts \\ []) do
    profile =
      Profile
      |> Ash.Changeset.for_create(
        :create_roster_member,
        %{first_name: name, paternal_last_name: "X", phone: opts[:phone]},
        actor: actor
      )
      |> Ash.create!()

    if group do
      Membership
      |> Ash.Changeset.for_create(:create, %{profile_id: profile.id, group_id: group.id},
        actor: actor
      )
      |> Ash.create!()
    end

    profile
  end

  defp keys(report), do: Enum.map(report.issues, & &1.key)

  test "flags a group with no leader" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Célula")
    group!(actor, org, "Célula Centro", type)

    report = SystemHealth.report(actor)

    assert :groups_without_leader in keys(report)

    issue = Enum.find(report.issues, &(&1.key == :groups_without_leader))
    assert issue.severity == :critical
    assert issue.title =~ "Célula Centro"
  end

  test "flags a group type that reports no event" do
    actor = admin_actor()
    org = org!(actor)
    reporting = type!(actor, org, "Célula")
    orphan = type!(actor, org, "Liderazgo")
    group = group!(actor, org, "Célula A", reporting)
    group!(actor, org, "Equipo", orphan)

    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        group_id: group.id,
        title: "Culto",
        is_recurring?: true,
        weekday: 7,
        tracks_attendance?: true,
        reporting_group_type_id: reporting.id
      },
      actor: actor
    )
    |> Ash.create!()

    report = SystemHealth.report(actor)
    issue = Enum.find(report.issues, &(&1.key == :types_without_events))

    assert issue
    assert issue.title =~ "Liderazgo"
    refute issue.title =~ "Célula"
  end

  test "does not flag container types or types with no groups" do
    actor = admin_actor()
    org = org!(actor)

    zone =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Zona",
          organization_id: org.id,
          allow_root?: true,
          settings: %{allow_direct_members?: false}
        },
        actor: actor
      )
      |> Ash.create!()

    _empty = type!(actor, org, "Sin grupos")
    group!(actor, org, "Zona Norte", zone)

    report = SystemHealth.report(actor)

    refute :types_without_events in keys(report)
  end

  test "flags two profiles that share a phone number" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Célula")
    group = group!(actor, org, "Célula A", type)

    roster_member!(actor, group, "Sofia", phone: "55 1842 7730")
    roster_member!(actor, group, "Sofía", phone: "5518427730")

    report = SystemHealth.report(actor)
    assert :duplicate_profiles in keys(report)
  end

  test "flags a user with no linked profile and a profile with no group" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Célula")
    _grouped = group!(actor, org, "Célula A", type)

    # admin_actor itself has a profile+user, so no "user without profile" from it;
    # seed a bare user:
    Ash.Seed.seed!(User, %{email: "bare-#{System.unique_integer()}@example.com"})

    roster_member!(actor, nil, "Sin Grupo")

    report = SystemHealth.report(actor)
    assert :users_without_profile in keys(report)
    assert :profiles_without_group in keys(report)
  end

  test "a healthy org produces no issues" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Célula")
    group = group!(actor, org, "Célula A", type)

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
      actor: actor
    )
    |> Ash.create!()

    leader = roster_member!(actor, group, "Líder")

    Membership
    |> Ash.Query.filter(profile_id == ^leader.id and group_id == ^group.id)
    |> Ash.read_one!(actor: actor)
    |> Ash.Changeset.for_update(:update, %{role: :leader}, actor: actor)
    |> Ash.update!()

    report = SystemHealth.report(actor)

    # admin_actor's own profile has no group, but admins are exempt from that check
    assert report.issues == []
    assert report.badges == %{}
  end

  test "stats carry the four base counts" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Célula")
    group!(actor, org, "Célula A", type)

    labels = SystemHealth.report(actor).stats |> Enum.map(& &1.label)
    assert labels == ["Personas", "Grupos", "Eventos", "Registro esta semana"]
  end

  test "«Registro esta semana» counts groups with marks this week, even for a shared event" do
    actor = admin_actor()
    org = org!(actor)
    type = type!(actor, org, "Célula")
    marked = group!(actor, org, "Célula A", type)
    group!(actor, org, "Célula B", type)
    ana = roster_member!(actor, marked, "Ana")

    event =
      Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          group_id: marked.id,
          title: "Culto",
          is_recurring?: true,
          weekday: 7,
          tracks_attendance?: true,
          reporting_group_type_id: type.id
        },
        actor: actor
      )
      |> Ash.create!()

    # The shared-event meeting is organization-scoped: group_id is nil.
    monday = Date.beginning_of_week(SgAdmin.LocalDate.today())

    event
    |> Ash.Changeset.for_update(:generate_meeting, %{week_date: monday}, authorize?: false)
    |> Ash.update!()

    SgAdmin.Groups.Attendance
    |> Ash.Query.filter(profile_id == ^ana.id)
    |> Ash.read_one!(authorize?: false)
    |> Ash.Changeset.for_update(:set_status, %{status: :present}, authorize?: false)
    |> Ash.update!()

    stat = Enum.find(SystemHealth.report(actor).stats, &(&1.label == "Registro esta semana"))
    assert stat.value == "1/2"
  end
end
