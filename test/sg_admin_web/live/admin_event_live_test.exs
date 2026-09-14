defmodule SgAdminWeb.AdminEventLiveTest do
  @moduledoc """
  `/admin/eventos/:id` (`design_handoff_admin` §5, PLAN.md Etapa 5): edit
  name / cadence / presence flag / reporting type, the live "Alcance
  resultante" recompute, and the destructive zone.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Event, Group, GroupType, Organization}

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

  defp event!(actor, org, type) do
    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        organization_id: org.id,
        title: "Culto dominical",
        is_recurring?: true,
        weekday: 7,
        tracks_attendance?: true,
        reporting_group_type_id: type.id
      },
      actor: actor
    )
    |> Ash.create!()
  end

  test "renders the event and its resulting scope", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    cell = type!(admin, org, "Célula")
    group!(admin, org, "Célula A", cell)
    group!(admin, org, "Célula B", cell)
    event = event!(admin, org, cell)

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/admin/eventos/#{event.id}")

    assert html =~ "Culto dominical"
    assert html =~ "Alcance resultante"
    # 2 groups of type Célula
    assert html =~ "2"
  end

  test "changing the reporting type recomputes the scope live without saving", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    cell = type!(admin, org, "Célula")
    disc = type!(admin, org, "Discipulado")
    group!(admin, org, "Célula A", cell)
    group!(admin, org, "Disc A", disc)
    group!(admin, org, "Disc B", disc)
    group!(admin, org, "Disc C", disc)
    event = event!(admin, org, cell)

    {:ok, view, html} = conn |> log_in_user(admin) |> live(~p"/admin/eventos/#{event.id}")
    assert html =~ ~r/tabular-nums">\s*1\s*</

    html =
      view
      |> form("#event-form", %{"reporting_group_type_id" => disc.id})
      |> render_change()

    assert html =~ ~r/tabular-nums">\s*3\s*</

    # not persisted
    assert Ash.get!(Event, event.id, actor: admin).reporting_group_type_id == cell.id
  end

  test "saving persists the name and presence flag", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    cell = type!(admin, org, "Célula")
    event = event!(admin, org, cell)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/eventos/#{event.id}")

    view
    |> form("#event-form", %{
      "title" => "Culto renombrado",
      "weekday" => "7",
      "reporting_group_type_id" => cell.id
    })
    |> render_submit()

    reloaded = Ash.get!(Event, event.id, actor: admin)
    assert reloaded.title == "Culto renombrado"
    refute reloaded.defines_presence?
  end

  test "new event form creates it and redirects to its detail", %{conn: conn} do
    admin = admin_actor()
    org!(admin)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/eventos/nuevo")

    {:error, {:live_redirect, %{to: to}}} =
      view
      |> form("#event-form", %{"title" => "Vigilia", "weekday" => "6"})
      |> render_submit()

    assert to =~ ~r"^/admin/eventos/[0-9a-f-]+$"

    created =
      Event
      |> Ash.Query.filter(title == "Vigilia")
      |> Ash.read_one!(actor: admin)

    assert created.weekday == 6
    assert created.is_recurring?
    refute created.tracks_attendance?
    refute created.defines_presence?
  end

  test "archiving returns to the list", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    cell = type!(admin, org, "Célula")
    event = event!(admin, org, cell)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/eventos/#{event.id}")

    render_click(view, "dialog_open", %{"which" => "archive"})

    assert {:error, {:live_redirect, %{to: "/admin/eventos"}}} = render_click(view, "archive")

    assert Ash.get!(Event, event.id, actor: admin, not_found_error?: false) == nil
  end
end
