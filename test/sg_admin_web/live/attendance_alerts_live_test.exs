defmodule SgAdminWeb.AttendanceAlertsLiveTest do
  @moduledoc """
  Covers the Alertas screen (PLAN.md Etapa 6, activity logging per
  `design_handoff_asistencia/ETAPA_8.md` §4c): a leader sees the alerts for
  their subtree, "Registrar contacto" logs an `Activity` and flips the row
  to attended, and the threshold control is admin-only.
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
    base = Date.beginning_of_week(Date.add(SgAdmin.LocalDate.today(), -7))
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
    service = event!(admin, group, type, "Culto", 7)
    history!(admin, group, service, ana, [:present, :absent, :absent, :absent])
    %{admin: admin, group: group, leader: leader, ana: ana}
  end

  test "a leader sees the alerts for their group and can log a contact", %{conn: conn} do
    %{leader: leader, ana: ana} = disconnecting_setup()
    form = "#contact-alert-#{ana.profile_id}-form"

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alerts")

    assert has_element?(view, "*", "Ana")
    assert has_element?(view, "*", "Se está desconectando")
    assert has_element?(view, "button", "Anotar contacto")
    assert has_element?(view, "p", "Llamar esta semana.")

    view |> element("button", "Anotar contacto") |> render_click()
    view |> form(form, %{kind: "call"}) |> render_submit()

    refute has_element?(view, "button", "Anotar contacto")
    assert has_element?(view, "*", "✓ Llamada ·")
    refute has_element?(view, "p", "Llamar esta semana.")
    assert has_element?(view, "p", "Ver si asiste la próxima semana.")
    assert has_element?(view, "button", "Deshacer")

    contacts =
      SgAdmin.FollowUp.Activity
      |> Ash.Query.filter(profile_id == ^ana.profile_id and kind == :call)
      |> Ash.read!(authorize?: false)

    assert length(contacts) == 1
  end

  test "a contact made before the person missed again says so and asks to call again",
       %{conn: conn} do
    %{leader: leader, ana: ana} = disconnecting_setup()

    Ash.Seed.seed!(SgAdmin.FollowUp.Activity, %{
      kind: :call,
      outcome: :reached,
      body: "Habló con ella",
      profile_id: ana.profile_id,
      occurred_on: Date.add(SgAdmin.LocalDate.today(), -14)
    })

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alerts")

    assert has_element?(view, "p", "volvió a faltar. Llamar de nuevo.")
    refute has_element?(view, "p", "Ver si asiste la próxima semana.")
  end

  test "a contact can be logged for an earlier day and keeps that day", %{conn: conn} do
    %{leader: leader, ana: ana} = disconnecting_setup()
    two_days_ago = Date.add(SgAdmin.LocalDate.today(), -2)
    form = "#contact-alert-#{ana.profile_id}-form"

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alerts")

    view |> element("button", "Anotar contacto") |> render_click()
    # «Otra fecha» reveals the calendar
    view |> form(form, %{day: "other"}) |> render_change()

    view
    |> form(form, %{kind: "call", day: "other", occurred_on: two_days_ago})
    |> render_submit()

    [contact] =
      SgAdmin.FollowUp.Activity
      |> Ash.Query.filter(profile_id == ^ana.profile_id and kind == :call)
      |> Ash.read!(authorize?: false)

    assert contact.occurred_on == two_days_ago
    assert has_element?(view, "p", "Contactado el")
  end

  test "«Ayer» logs the contact for yesterday", %{conn: conn} do
    %{leader: leader, ana: ana} = disconnecting_setup()
    yesterday = Date.add(SgAdmin.LocalDate.today(), -1)

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alerts")

    view |> element("button", "Anotar contacto") |> render_click()

    view
    |> form("#contact-alert-#{ana.profile_id}-form", %{kind: "visit", day: "yesterday"})
    |> render_submit()

    assert [%{occurred_on: ^yesterday}] =
             SgAdmin.FollowUp.Activity
             |> Ash.Query.filter(profile_id == ^ana.profile_id and kind == :visit)
             |> Ash.read!(authorize?: false)
  end

  test "a contact older than the alert window no longer silences the alert", %{conn: conn} do
    %{leader: leader, ana: ana} = disconnecting_setup()
    long_ago = Date.add(SgAdmin.LocalDate.today(), -120)

    SgAdmin.FollowUp.log_activity!(
      %{kind: :call, profile_id: ana.profile_id, occurred_on: long_ago},
      actor: leader
    )

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alerts")

    assert has_element?(view, "button", "Anotar contacto")
    assert has_element?(view, "p", "Llamar esta semana.")
  end

  test "an activity cannot be logged for a future day" do
    %{leader: leader, ana: ana} = disconnecting_setup()
    tomorrow = Date.add(SgAdmin.LocalDate.today(), 1)

    assert {:error, error} =
             SgAdmin.FollowUp.log_activity(
               %{kind: :visit, profile_id: ana.profile_id, occurred_on: tomorrow},
               actor: leader
             )

    assert Exception.message(error) =~ "fecha futura"
  end

  test "occurred_on defaults to today when no day is given" do
    %{leader: leader, ana: ana} = disconnecting_setup()

    activity =
      SgAdmin.FollowUp.log_activity!(
        %{kind: :call, profile_id: ana.profile_id},
        actor: leader
      )

    assert activity.occurred_on == SgAdmin.LocalDate.today()
  end

  defp give_phone!(profile_id) do
    Profile
    |> Ash.get!(profile_id, authorize?: false)
    |> Ash.Seed.update!(%{phone: "+5215512345678"})
  end

  defp logged_contacts(profile_id, kind) do
    SgAdmin.FollowUp.Activity
    |> Ash.Query.filter(profile_id == ^profile_id and kind == ^kind)
    |> Ash.read!(authorize?: false)
  end

  # Hoy and Alertas render the same contact panel, so the same tap does the
  # same thing: it logs the contact, the row reads «✓ …» and can be undone.
  for {screen, path, panel} <- [{"Hoy", "/", "home"}, {"Alertas", "/alerts", "alert"}] do
    test "#{screen}: WhatsApp and Llamar log the contact in one tap and it can be undone",
         %{conn: conn} do
      %{leader: leader, ana: ana} = disconnecting_setup()
      give_phone!(ana.profile_id)
      id = "#contact-#{unquote(panel)}-#{ana.profile_id}"

      {:ok, view, _html} = conn |> log_in_user(leader) |> live(unquote(path))

      assert has_element?(view, "#{id}-wa[href^='https://wa.me/5215512345678']")
      assert has_element?(view, "#{id}-call[href='tel:+5215512345678']")
      refute has_element?(view, "button", "Anotar contacto")

      view |> element("#{id}-wa") |> render_click()

      assert has_element?(view, id, "✓ Mensaje")
      refute has_element?(view, "#{id}-wa")
      assert length(logged_contacts(ana.profile_id, :message)) == 1

      view |> element("#{id} button", "Deshacer") |> render_click()

      assert has_element?(view, "#{id}-wa")
      assert logged_contacts(ana.profile_id, :message) == []
    end
  end

  test "Llamar logs a call", %{conn: conn} do
    %{leader: leader, ana: ana} = disconnecting_setup()
    give_phone!(ana.profile_id)

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/")

    view |> element("#contact-home-#{ana.profile_id}-call") |> render_click()

    assert has_element?(view, "#contact-home-#{ana.profile_id}", "✓ Llamada")
    assert [%{body: "Llamada"}] = logged_contacts(ana.profile_id, :call)
  end

  test "«No contestó» after Llamar keeps the attempt but the person stays in the list",
       %{conn: conn} do
    %{leader: leader, ana: ana} = disconnecting_setup()
    give_phone!(ana.profile_id)
    id = "#contact-alert-#{ana.profile_id}"

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alerts")

    view |> element("#{id}-call") |> render_click()
    assert has_element?(view, id, "✓ Llamada")

    view |> element("#{id} button", "No contestó") |> render_click()

    assert render(view) =~ "Quedó anotado como intento"
    assert has_element?(view, "#{id}-call")
    assert has_element?(view, "p", "Llamar esta semana.")
    refute has_element?(view, id, "✓ Llamada")

    # still on the timeline, as an attempt
    assert [%{outcome: :not_reached}] = logged_contacts(ana.profile_id, :call)
  end

  test "the form can record a call that was not answered without counting as contact",
       %{conn: conn} do
    %{leader: leader, ana: ana} = disconnecting_setup()
    form = "#contact-alert-#{ana.profile_id}-form"

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alerts")

    view |> element("button", "Anotar contacto") |> render_click()
    assert has_element?(view, "#{form} input[name='outcome'][value='not_reached']")

    view |> form(form, %{kind: "call", outcome: "not_reached"}) |> render_submit()

    assert render(view) =~ "Quedó anotado como intento"
    assert has_element?(view, "button", "Anotar contacto")
    assert has_element?(view, "p", "Llamar esta semana.")
    assert [%{outcome: :not_reached}] = logged_contacts(ana.profile_id, :call)
  end

  test "a message has no «not reached» option", %{conn: conn} do
    %{leader: leader, ana: ana} = disconnecting_setup()
    form = "#contact-alert-#{ana.profile_id}-form"

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alerts")

    view |> element("button", "Anotar contacto") |> render_click()
    view |> form(form, %{kind: "message"}) |> render_change()

    refute has_element?(view, "#{form} input[name='outcome']")
  end

  test "a contact logged from Alertas shows on Hoy too (same recent-contact lookup)",
       %{conn: conn} do
    %{leader: leader, ana: ana} = disconnecting_setup()
    give_phone!(ana.profile_id)
    conn = log_in_user(conn, leader)

    {:ok, alerts, _html} = live(conn, ~p"/alerts")
    alerts |> element("#contact-alert-#{ana.profile_id}-call") |> render_click()

    {:ok, home, _html} = live(conn, ~p"/")
    assert has_element?(home, "#contact-home-#{ana.profile_id}", "✓ Llamada")
  end

  test "the Hoy KPI counts only who still needs contact and tallies the attended ones",
       %{conn: conn} do
    %{leader: leader, ana: ana} = disconnecting_setup()
    give_phone!(ana.profile_id)
    conn = log_in_user(conn, leader)

    {:ok, home, _html} = live(conn, ~p"/?view=metrics")
    assert has_element?(home, "*", "Por contactar")
    refute has_element?(home, "a", "ya atendida")

    {:ok, alerts, _html} = live(conn, ~p"/alerts")
    alerts |> element("#contact-alert-#{ana.profile_id}-call") |> render_click()

    {:ok, home, _html} = live(conn, ~p"/?view=metrics")
    assert has_element?(home, "a", "1 ya atendida")
  end

  test "the absence-reason card lists who had each reason", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Grupo")
    group = group!(admin, org, "Los Olivos", type)
    leader = leader_of(group)
    beto = member!(admin, group, "Beto")
    service = event!(admin, group, type, "Culto", 7)

    history!(admin, group, service, beto, [
      :present,
      :present,
      {:justified, :illness},
      {:justified, :illness}
    ])

    {:ok, home, _html} = conn |> log_in_user(leader) |> live(~p"/?view=metrics")

    # one name per reason even when the person repeats it
    assert has_element?(home, "details p", "Beto")
    refute has_element?(home, "details p", "Beto, Beto")
  end

  test "the owner picker is prominent without an owner and compact once assigned",
       %{conn: conn} do
    %{leader: leader, ana: ana} = disconnecting_setup()

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alerts")

    assert has_element?(view, "label", "Responsable de seguimiento")
    refute has_element?(view, "details", "Cambiar")

    view
    |> form("#alert-owner-#{ana.profile_id}", %{
      owner_id: Ash.load!(leader, :profile, authorize?: false).profile.id
    })
    |> render_change()

    refute has_element?(view, "label", "Responsable de seguimiento")
    assert has_element?(view, "details", "Responsable:")
    assert has_element?(view, "details", "Yo mismo")
    assert has_element?(view, "details", "Cambiar")
  end

  test "a leader sees the followup block for someone away a while with a reason, and " <>
         "registering a contact from it postpones the row (Etapa 8b)",
       %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Grupo")
    group = group!(admin, org, "Los Olivos", type)
    leader = leader_of(group)
    beto = member!(admin, group, "Beto")
    service = event!(admin, group, type, "Culto", 7)

    history!(admin, group, service, beto, [
      :present,
      :present,
      {:justified, :illness},
      {:justified, :illness}
    ])

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alerts")

    assert has_element?(view, "*", "Ya atendidas")
    assert has_element?(view, "*", "Beto")
    assert has_element?(view, "*", "2 semanas sin Culto · enfermedad")
    refute has_element?(view, "button", "Anotar contacto")

    SgAdmin.FollowUp.log_activity!(
      %{kind: :call, profile_id: beto.profile_id, body: "Hablamos"},
      actor: leader
    )

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alerts")

    refute has_element?(view, "*", "Beto")
  end

  describe "Abrir seguimiento" do
    alias SgAdmin.FollowUp

    defp away_with_reason_setup do
      admin = admin_actor()
      org = org!(admin)
      type = type!(admin, org, "Grupo")
      group = group!(admin, org, "Los Olivos", type)
      leader = leader_of(group)
      beto = member!(admin, group, "Beto")
      service = event!(admin, group, type, "Culto", 7)

      history!(admin, group, service, beto, [
        :present,
        :present,
        {:justified, :illness},
        {:justified, :illness}
      ])

      %{admin: admin, org: org, leader: leader, beto: beto}
    end

    test "without a flagged route there is no button", %{conn: conn} do
      %{leader: leader} = away_with_reason_setup()

      {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alerts")

      refute has_element?(view, "button", "Abrir seguimiento")
    end

    test "opens a case in the flagged route's initial stage and then shows its stage",
         %{conn: conn} do
      %{admin: admin, org: org, leader: leader, beto: beto} = away_with_reason_setup()

      %{track: track, stages: [initial | _]} =
        SgAdmin.FollowUpFixtures.track!(admin, org.id, stages: ["Pendiente", "En proceso"])

      FollowUp.set_absence_followup!(track, actor: admin)

      {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alerts")

      view |> element("button", "Abrir seguimiento") |> render_click()

      assert [%{stage_id: stage_id}] =
               FollowUp.list_follow_up_cases_for_profile!(beto.profile_id, actor: admin)

      assert stage_id == initial.id
      refute has_element?(view, "button", "Abrir seguimiento")
      assert has_element?(view, "a", "Ver seguimiento")
    end
  end

  test "the rule is shown read-only, with an admin link to configure it", %{conn: conn} do
    %{leader: leader} = disconnecting_setup()

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/alerts")

    assert has_element?(view, "*", "Alerta tras 3 ausencias seguidas")
    refute has_element?(view, "button[phx-click='set-threshold']")
    refute has_element?(view, "a", "Configurar la regla")
  end
end
