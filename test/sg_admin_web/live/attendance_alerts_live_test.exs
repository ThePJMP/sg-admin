defmodule SgAdminWeb.AttendanceAlertsLiveTest do
  @moduledoc """
  Covers the Alertas screen (PLAN.md Etapa 6): a leader sees the alerts for
  their subtree, "Registrar contacto" logs an `AttendanceContact` and flips
  the row to attended, and the threshold control is admin-only.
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

  @reason_names %{illness: "Enfermedad", travel: "Viaje", work_or_study: "Trabajo o estudio"}

  defp reason_id!(group, atom) do
    name = Map.fetch!(@reason_names, atom)

    SgAdmin.Groups.list_absence_reasons!(authorize?: false)
    |> Enum.find(&(&1.organization_id == group.organization_id and &1.name == name))
    |> Map.fetch!(:id)
  end

  defp leader_of(group) do
    admin = admin_actor()
    user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})

    profile =
      Ash.Seed.seed!(Profile, %{name: "Lider #{System.unique_integer()}", user_id: user.id})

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

  defp weeks do
    base = Date.beginning_of_week(Date.add(Date.utc_today(), -7))
    for i <- 3..0//-1, do: Date.add(base, -7 * i)
  end

  defp history!(actor, group, event, membership, statuses) do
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

      attrs =
        case status do
          nil -> nil
          {s, reason} -> %{status: s, absence_reason_id: reason_id!(group, reason)}
          s -> %{status: s}
        end

      if attrs do
        SgAdmin.Groups.Attendance
        |> Ash.Query.filter(meeting_id == ^m.id and profile_id == ^membership.profile_id)
        |> Ash.read_one!(actor: actor)
        |> Ash.Changeset.for_update(:set_status, attrs, actor: actor)
        |> Ash.update!()
      end
    end)
  end

  defp disconnecting_setup do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Grupo")
    group = group!(admin, org, "Los Olivos", type)
    leader = leader_of(group)
    ana = member!(admin, group, "Ana")
    culto = event!(admin, group, type, "Culto", 7)
    history!(admin, group, culto, ana, [:present, :absent, :absent, :absent])
    %{admin: admin, group: group, leader: leader, ana: ana}
  end

  test "a leader sees the alerts for their group and can log a contact", %{conn: conn} do
    %{leader: leader, ana: ana} = disconnecting_setup()

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alertas")

    assert has_element?(view, "*", "Ana")
    assert has_element?(view, "*", "Se está desconectando")
    assert has_element?(view, "button", "Registrar contacto")

    view
    |> element("button", "Registrar contacto")
    |> render_click()

    refute has_element?(view, "button", "Registrar contacto")
    assert has_element?(view, "*", "Contacto ·")

    contacts =
      SgAdmin.Groups.AttendanceContact
      |> Ash.Query.filter(profile_id == ^ana.profile_id)
      |> Ash.read!(authorize?: false)

    assert length(contacts) == 1
  end

  test "a leader sees the followup block for someone away a while with a reason", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Grupo")
    group = group!(admin, org, "Los Olivos", type)
    leader = leader_of(group)
    beto = member!(admin, group, "Beto")
    culto = event!(admin, group, type, "Culto", 7)

    history!(admin, group, culto, beto, [
      :present,
      :present,
      {:justified, :illness},
      {:justified, :illness}
    ])

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alertas")

    assert has_element?(view, "*", "En seguimiento")
    assert has_element?(view, "*", "Beto")
    assert has_element?(view, "*", "2 semanas sin Culto · enfermedad")
    refute has_element?(view, "button", "Registrar contacto")
  end

  test "the threshold control is disabled for a non-admin leader", %{conn: conn} do
    %{leader: leader} = disconnecting_setup()

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alertas")

    assert has_element?(view, "button[phx-click='set-threshold'][disabled]")
  end

  test "an admin can raise the threshold and the alert clears", %{conn: conn} do
    %{admin: admin, group: group} = disconnecting_setup()

    # Make the admin a leader too so they have a scope.
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{
        group_id: group.id,
        profile_id: SgAdmin.Groups.Checks.ActorProfile.id(admin),
        role: :leader
      },
      actor: admin
    )
    |> Ash.create!()

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/alertas")

    assert has_element?(view, "*", "Ana")

    view
    |> element("button[phx-click='set-threshold'][phx-value-value='4']")
    |> render_click()

    refute has_element?(view, "td", "Ana")
    assert has_element?(view, "*", "Nadie en alerta con el umbral actual.")
  end
end
