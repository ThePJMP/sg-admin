defmodule SgAdminWeb.AdminGroupTypeLiveTest do
  @moduledoc """
  `/admin/group-types/:id` (`design_handoff_admin` "Detalle de tipo de grupo"):
  edit name / `allow_root?` / settings in one save, toggle the "Qué puede
  contener" nesting rules instantly, and the destructive zone.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Event, GroupType, GroupTypeNesting, Organization}

  require Ash.Query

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

  defp type!(actor, org, name, attrs \\ %{}) do
    GroupType
    |> Ash.Changeset.for_create(
      :create,
      Map.merge(%{name: name, organization_id: org.id, allow_root?: false}, attrs),
      actor: actor
    )
    |> Ash.create!()
  end

  test "creating a type redirects to its detail page", %{conn: conn} do
    admin = admin_actor()
    _org = org!(admin)

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/group-types/new")

    {:error, {:live_redirect, %{to: to}}} =
      view
      |> form("#group-type-form", %{"name" => "Ministerio", "allow_root?" => "true"})
      |> render_submit()

    assert to =~ ~r"^/admin/group-types/[0-9a-f-]+$"

    type = GroupType |> Ash.read!(actor: admin) |> Enum.find(&(&1.name == "Ministerio"))
    assert type.allow_root?
  end

  test "renders the type detail with its aside", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Red", %{allow_root?: true})

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/admin/group-types/#{type.id}")

    assert html =~ "Red"
    assert html =~ "Qué puede contener"
    assert html =~ "Eventos que reporta"
    assert html =~ "Alcance"
  end

  test "saving persists name, allow_root? and settings in one shot", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Red")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/group-types/#{type.id}")

    view
    |> form("#group-type-form", %{
      "name" => "Red renombrada",
      "allow_root?" => "true",
      "shows_nested_members?" => "true",
      "member_creation_mode" => "requires_approval",
      "leader_label" => "Pastor de red"
    })
    |> render_submit()

    reloaded = Ash.get!(GroupType, type.id, actor: admin)
    assert reloaded.name == "Red renombrada"
    assert reloaded.allow_root?
    assert reloaded.settings.shows_nested_members?
    assert reloaded.settings.member_creation_mode == :requires_approval
    assert reloaded.settings.leader_label == "Pastor de red"
    # unchecked box clears
    refute reloaded.settings.allow_leader_subgroups?
  end

  test "the follow-up flag is on by default, shown checked and switchable", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Mentoreo")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/group-types/#{type.id}")

    assert has_element?(view, "input[name='follow_up_assignable?'][type=checkbox][checked]")

    # Saving without touching it keeps it on…
    view |> form("#group-type-form", %{"name" => "Mentoreo"}) |> render_submit()
    assert Ash.get!(GroupType, type.id, actor: admin).settings.follow_up_assignable? == true

    # A type that has it off shows it unchecked and stays off after saving.
    off = type!(admin, org, "Zona", %{settings: %{follow_up_assignable?: false}})
    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/group-types/#{off.id}")

    refute has_element?(view, "input[name='follow_up_assignable?'][type=checkbox][checked]")
    view |> form("#group-type-form", %{"name" => "Zona"}) |> render_submit()
    refute Ash.get!(GroupType, off.id, actor: admin).settings.follow_up_assignable?

    # Checking it turns it on.
    view
    |> form("#group-type-form", %{"name" => "Zona", "follow_up_assignable?" => "true"})
    |> render_submit()

    assert Ash.get!(GroupType, off.id, actor: admin).settings.follow_up_assignable?
  end

  test "toggling a child type creates and destroys the nesting rule", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    network = type!(admin, org, "Red")
    zone = type!(admin, org, "Zona")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/group-types/#{network.id}")

    view
    |> element("input[phx-click='toggle_child_type'][phx-value-child-id='#{zone.id}']")
    |> render_click()

    assert GroupTypeNesting
           |> Ash.Query.filter(parent_type_id == ^network.id and child_type_id == ^zone.id)
           |> Ash.read!(actor: admin) != []

    view
    |> element("input[phx-click='toggle_child_type'][phx-value-child-id='#{zone.id}']")
    |> render_click()

    assert GroupTypeNesting
           |> Ash.Query.filter(parent_type_id == ^network.id and child_type_id == ^zone.id)
           |> Ash.read!(actor: admin) == []
  end

  test "lists the events that report this type", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Célula")

    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        title: "Culto dominical",
        organization_id: org.id,
        reporting_group_type_id: type.id,
        is_recurring?: true,
        weekday: 7,
        tracks_attendance?: true
      },
      actor: admin
    )
    |> Ash.create!()

    {:ok, _view, html} = conn |> log_in_user(admin) |> live(~p"/admin/group-types/#{type.id}")

    assert html =~ "Culto dominical"
  end

  test "archiving from the destructive zone returns to the list", %{conn: conn} do
    admin = admin_actor()
    org = org!(admin)
    type = type!(admin, org, "Descartable")

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/admin/group-types/#{type.id}")

    render_click(view, "dialog_open", %{"which" => "archive"})

    assert {:error, {:live_redirect, %{to: "/admin/group-types"}}} = render_click(view, "archive")

    assert Ash.get!(GroupType, type.id, actor: admin, not_found_error?: false) == nil
  end
end
