defmodule SgAdminWeb.ProfileLiveTest do
  @moduledoc """
  Covers access to the profile-detail view: admins can view/edit anyone,
  leaders can view/edit people within their managed subtree (directly led
  group or a descendant), a person can always view/edit their own profile,
  and unrelated logged-in users are forbidden. Also covers that editing
  recomposes `:name` from the split name fields and that the groups list
  reflects the target's memberships.
  """
  use SgAdminWeb.ConnCase, async: true

  import Phoenix.LiveViewTest
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, Membership, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp create_group!(actor, name, parent \\ nil) do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
      |> Ash.create!()

    Group
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, organization_id: org.id, parent_id: parent && parent.id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp create_person!(name) do
    user = Ash.Seed.seed!(User, %{email: "person-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})

    {user, profile}
  end

  defp add_member!(actor, group, profile, role \\ :member) do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: profile.id, group_id: group.id, role: role},
      actor: actor
    )
    |> Ash.create!()
  end

  defp leader_actor(actor, group) do
    user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Lider", user_id: user.id})
    add_member!(actor, group, profile, :leader)
    user
  end

  test "an admin can view and edit any profile, seeing all their groups", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Grupo A")
    {_user, profile} = create_person!("Ana Pérez")
    add_member!(admin, group, profile)

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/profiles/#{profile.id}")

    assert has_element?(view, "h1", "Ana Pérez")
    assert has_element?(view, "a", "Grupo A")

    view |> element("button", "Editar") |> render_click()

    view
    |> form("form[phx-submit='save']", %{
      first_name: "Ana",
      paternal_last_name: "Pérez",
      maternal_last_name: "López",
      occupation: "Doctora"
    })
    |> render_submit()

    assert has_element?(view, "h1", "Ana Pérez López")
    assert has_element?(view, "*", "Doctora")
  end

  test "a leader can view a profile of someone in a group they lead", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Grupo A")
    leader = leader_actor(admin, group)
    {_user, profile} = create_person!("Ana Pérez")
    add_member!(admin, group, profile)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/profiles/#{profile.id}")

    assert has_element?(view, "h1", "Ana Pérez")
  end

  test "a leader can view a profile of someone in a descendant group", %{conn: conn} do
    admin = admin_actor()
    ancestor = create_group!(admin, "Zona")
    group = create_group!(admin, "Célula", ancestor)
    leader = leader_actor(admin, ancestor)
    {_user, profile} = create_person!("Ana Pérez")
    add_member!(admin, group, profile)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/profiles/#{profile.id}")

    assert has_element?(view, "h1", "Ana Pérez")
    assert has_element?(view, "a", "Célula")
  end

  test "a leader cannot view a profile of someone outside their managed subtree", %{conn: conn} do
    admin = admin_actor()
    group_a = create_group!(admin, "Grupo A")
    group_b = create_group!(admin, "Grupo B")
    leader_a = leader_actor(admin, group_a)
    {_user, profile} = create_person!("Ana Pérez")
    add_member!(admin, group_b, profile)

    assert_raise Ash.Error.Invalid, fn ->
      conn
      |> log_in_user(leader_a)
      |> live(~p"/profiles/#{profile.id}")
    end
  end

  test "a person can always view and edit their own profile", %{conn: conn} do
    {user, profile} = create_person!("Ana Pérez")

    {:ok, view, _html} =
      conn
      |> log_in_user(user)
      |> live(~p"/profiles/#{profile.id}")

    assert has_element?(view, "h1", "Ana Pérez")

    view |> element("button", "Editar") |> render_click()

    view
    |> form("form[phx-submit='save']", %{first_name: "Ana", paternal_last_name: "Renombrada"})
    |> render_submit()

    assert has_element?(view, "h1", "Ana Renombrada")
  end

  test "a leader can add a note and it shows in the timeline", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Grupo A")
    leader = leader_actor(admin, group)
    {_user, profile} = create_person!("Ana Pérez")
    add_member!(admin, group, profile)

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/profiles/#{profile.id}")

    view |> element("button", "Agregar una nota") |> render_click()

    view
    |> form("form[phx-submit='add_note']", %{body: "Cambió de turno en el trabajo."})
    |> render_submit()

    assert has_element?(view, "*", "Cambió de turno en el trabajo.")

    notes =
      SgAdmin.Groups.Activity
      |> Ash.Query.filter(kind == :note)
      |> Ash.read!(authorize?: false)

    assert [%{body: "Cambió de turno en el trabajo."}] = notes
  end

  test "an absence-reason note from capture appears in the notes timeline", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin, "Grupo A")
    {_user, profile} = create_person!("Ana Pérez")
    add_member!(admin, group, profile)

    meeting =
      SgAdmin.Groups.Meeting
      |> Ash.Changeset.for_create(:create, %{group_id: group.id, week_date: ~D[2026-08-24]},
        actor: admin
      )
      |> Ash.create!()

    SgAdmin.Groups.Attendance
    |> Ash.Query.filter(meeting_id == ^meeting.id and profile_id == ^profile.id)
    |> Ash.read_one!(actor: admin)
    |> Ash.Changeset.for_update(
      :set_status,
      %{status: :absent, absence_reason_note: "Cambió de turno"},
      actor: admin
    )
    |> Ash.update!()

    {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/profiles/#{profile.id}")

    assert has_element?(view, "*", "Cambió de turno")
    assert has_element?(view, "*", "Ausencia ·")
  end

  test "an unrelated logged-in user cannot view someone else's profile", %{conn: conn} do
    {other_user, _profile} = create_person!("Otro")
    {_user, profile} = create_person!("Ana Pérez")

    assert_raise Ash.Error.Invalid, fn ->
      conn
      |> log_in_user(other_user)
      |> live(~p"/profiles/#{profile.id}")
    end
  end

  describe "photo consent + household (ETAPA_9.md §9c)" do
    test "toggling photo consent flips the badge and stamps a date", %{conn: conn} do
      admin = admin_actor()
      group = create_group!(admin, "Grupo A")
      {_user, profile} = create_person!("Ana Pérez")
      add_member!(admin, group, profile)

      {:ok, view, _html} = conn |> log_in_user(admin) |> live(~p"/profiles/#{profile.id}")

      assert has_element?(view, "button", "No")

      view |> element("button", "No") |> render_click()

      assert has_element?(view, "button", "Sí")
      assert has_element?(view, "*", "desde ")

      reloaded = Ash.get!(Profile, profile.id, authorize?: false)
      assert reloaded.photo_consent == true
      assert reloaded.photo_consent_at != nil
    end

    test "a leader can create a household from the profile and see the founding member", %{
      conn: conn
    } do
      admin = admin_actor()
      group = create_group!(admin, "Grupo A")
      leader = leader_actor(admin, group)
      {_user, profile} = create_person!("Ana Pérez")
      add_member!(admin, group, profile)

      {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/profiles/#{profile.id}")

      view |> element("button", "+ Agregar a un hogar") |> render_click()

      view
      |> form("form[phx-submit='create_household']", %{name: "Familia Pérez"})
      |> render_submit()

      assert has_element?(view, "*", "Familia Pérez")
      assert has_element?(view, "button", "Salir del hogar")

      reloaded = Ash.get!(Profile, profile.id, authorize?: false)
      assert reloaded.household_id != nil
    end

    test "leaving a household clears it from the profile", %{conn: conn} do
      admin = admin_actor()
      group = create_group!(admin, "Grupo A")
      leader = leader_actor(admin, group)
      {_user, profile} = create_person!("Ana Pérez")
      add_member!(admin, group, profile)

      SgAdmin.Accounts.Household
      |> Ash.Changeset.for_create(:create, %{name: "Familia Pérez", profile_id: profile.id},
        actor: leader
      )
      |> Ash.create!()

      {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/profiles/#{profile.id}")

      assert has_element?(view, "*", "Familia Pérez")

      view |> element("button", "Salir del hogar") |> render_click()

      assert has_element?(view, "button", "+ Agregar a un hogar")

      reloaded = Ash.get!(Profile, profile.id, authorize?: false)
      assert reloaded.household_id == nil
    end
  end
end
