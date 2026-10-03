defmodule SgAdminWeb.AdminAbsenceReasonsLiveTest do
  @moduledoc """
  Tabla de Motivos de ausencia (`/admin/absence-reasons`) — `design_handoff_admin`
  §3, PLAN.md Etapa 8: crear un motivo, alternar si corta la racha, y
  archivarlo (sale del bottom sheet, el historial lo conserva).

  La tabla lista los motivos de toda la organización; el panel asume una
  sola, así que las pruebas no dependen de cuál organización elige el mount.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.{AbsenceReason, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{
        email: "admin-#{System.unique_integer([:positive])}@x.mx",
        admin: true
      })

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp org!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Iglesia #{System.unique_integer([:positive])}"},
      actor: actor
    )
    |> Ash.create!()
  end

  defp reason!(actor, org, name, breaks_streak? \\ true) do
    Groups.create_absence_reason!(
      %{name: name, breaks_streak?: breaks_streak?, organization_id: org.id},
      actor: actor
    )
  end

  test "a non-admin is redirected away", %{conn: conn} do
    user = Ash.Seed.seed!(User, %{email: "u-#{System.unique_integer([:positive])}@x.mx"})
    Ash.Seed.seed!(Profile, %{name: "Reg", user_id: user.id})

    assert {:error, {:redirect, %{to: "/"}}} =
             conn |> log_in_user(user) |> live(~p"/admin/absence-reasons")
  end

  test "lists the org's reasons with their streak effect", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    reason!(admin, org, "Enfermedad ZZ", true)
    reason!(admin, org, "Trabajo ZZ", false)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/absence-reasons")

    html = render_async(view)
    assert html =~ "Enfermedad ZZ"
    assert html =~ "Trabajo ZZ"
    assert html =~ "Corta la racha"
    assert html =~ "No corta la racha"
  end

  test "creates a new reason", %{conn: conn} do
    admin = admin_actor()
    _org = org!(admin)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/absence-reasons")

    view |> element("button", "Nuevo motivo") |> render_click()

    view
    |> form("form[phx-submit='create']", %{"name" => "Cuarentena QQ", "breaks_streak" => "on"})
    |> render_submit()

    created =
      Groups.list_absence_reasons!(authorize?: false)
      |> Enum.find(&(&1.name == "Cuarentena QQ"))

    assert created.breaks_streak?
  end

  test "toggles whether a reason breaks the streak", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    reason = reason!(admin, org, "Congreso YY", true)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/absence-reasons")
    render_async(view)

    view
    |> element("button[phx-click='toggle_streak'][phx-value-id='#{reason.id}']")
    |> render_click()

    refute Ash.get!(AbsenceReason, reason.id, actor: admin).breaks_streak?
  end

  test "archiving a reason removes its row from the active segment", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    reason = reason!(admin, org, "Mudanza XX", true)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/absence-reasons")
    render_async(view)

    assert render(view) =~ "Mudanza XX"

    view
    |> element("button[phx-click='toggle_archive'][phx-value-id='#{reason.id}']")
    |> render_click()

    refute render_async(view) =~ "Mudanza XX"

    assert Ash.get!(AbsenceReason, reason.id, actor: admin, action: :all_including_archived).archived_at
  end
end
