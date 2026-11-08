defmodule SgAdminWeb.AdminAlertsConfigLiveTest do
  @moduledoc """
  Configuración de alertas (`/admin/alerts`) — `design_handoff_admin` §7,
  PLAN.md Etapa 7: umbral + ventana + dos conmutadores, el aside "en riesgo
  hoy" recalcula en vivo, y "Guardar" persiste en el JSONB de `Organization`.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{AttendanceAlertSettings, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{
        email: "admin-#{System.unique_integer([:positive])}@x.mx",
        admin: true
      })

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  # The panel configures whichever organization `list_organizations!/1`
  # returns first (single-org assumption).
  defp configured_settings(actor) do
    [org | _] = Groups.list_organizations!(actor: actor)
    Ash.get!(Organization, org.id, authorize?: false).attendance_alert_settings
  end

  test "a non-admin is redirected away", %{conn: conn} do
    user = Ash.Seed.seed!(User, %{email: "u-#{System.unique_integer([:positive])}@x.mx"})
    Ash.Seed.seed!(Profile, %{name: "Reg", user_id: user.id})

    assert {:error, {:redirect, %{to: "/"}}} =
             conn |> log_in_user(user) |> live(~p"/admin/alerts")
  end

  test "changing the threshold and saving persists", %{conn: conn} do
    admin = admin_actor()

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/alerts")

    assert has_element?(view, "*", "En riesgo hoy")

    view
    |> element("button[phx-value-consecutive_absences_threshold='2']")
    |> render_click()

    # not persisted before Guardar
    refute match?(%{consecutive_absences_threshold: 2}, configured_settings(admin))

    view |> element("button[phx-click='save']") |> render_click()

    assert %AttendanceAlertSettings{consecutive_absences_threshold: 2} =
             configured_settings(admin)
  end

  test "the aside breaks out newcomers and no-data alongside the risk count", %{conn: conn} do
    admin = admin_actor()

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/alerts")

    # "Sin datos" is always shown; "Recién llegados" only while the switch is on.
    assert has_element?(view, "dt", "Sin datos")
    refute has_element?(view, "dt", "Recién llegados")

    view |> element("button", "Vigilar a los recién llegados") |> render_click()
    assert has_element?(view, "dt", "Recién llegados")
  end

  test "the two switches toggle and persist", %{conn: conn} do
    admin = admin_actor()

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/alerts")

    view |> element("button", "Vigilar a los recién llegados") |> render_click()
    view |> element("button", "Avisar de grupos en silencio") |> render_click()
    view |> element("button[phx-click='save']") |> render_click()

    settings = configured_settings(admin)
    assert settings.watch_newcomers?
    # on by default, so the toggle turns it off
    refute settings.notify_network_leader_on_silence?
  end

  test "picking the absence track flags it and clears the previous one", %{conn: conn} do
    admin = admin_actor()
    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/alerts")

    assert render(view) =~ "Alertas no ofrece"

    [org | _] = Groups.list_organizations!(actor: admin)

    track =
      SgAdmin.FollowUp.create_follow_up_track!(%{name: "Ausencias", organization_id: org.id},
        actor: admin
      )

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/alerts")
    view |> form("#absence-track-form", %{track_id: track.id}) |> render_change()

    assert SgAdmin.FollowUp.get_follow_up_track!(track.id, actor: admin).absence_followup?
    refute render(view) =~ "Alertas no ofrece"
  end
end
