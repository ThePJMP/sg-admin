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
    |> form("#contact-profile-#{profile.id}-form", %{
      kind: "note",
      body: "Cambió de turno en el trabajo."
    })
    |> render_submit()

    assert has_element?(view, "*", "Cambió de turno en el trabajo.")

    notes =
      SgAdmin.FollowUp.Activity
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
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Familia Pérez", profile_id: profile.id, organization_id: group.organization_id},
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

  # A leader of `group`, a member `Ana` of it, and the view open on her profile.
  defp leader_viewing_ana!(conn) do
    admin = admin_actor()
    group = create_group!(admin, "Grupo A")
    leader = leader_actor(admin, group)
    {_user, ana} = create_person!("Ana Pérez")
    add_member!(admin, group, ana)
    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/profiles/#{ana.id}")
    %{admin: admin, group: group, leader: leader, ana: ana, view: view}
  end

  defp panel_form(profile), do: "#contact-profile-#{profile.id}-form"

  defp activities(kind) do
    SgAdmin.FollowUp.Activity |> Ash.Query.filter(kind == ^kind) |> Ash.read!(authorize?: false)
  end

  describe "editing" do
    test "a leader edits a member's data and the name is recomposed", %{conn: conn} do
      %{view: view, ana: ana} = leader_viewing_ana!(conn)

      view |> element("button", "Editar") |> render_click()
      assert has_element?(view, "form[phx-submit='save']")

      view |> element("button", "Cancelar") |> render_click()
      refute has_element?(view, "form[phx-submit='save']")

      view |> element("button", "Editar") |> render_click()

      view
      |> form("form[phx-submit='save']", %{first_name: "Ana", paternal_last_name: "Gómez"})
      |> render_submit()

      assert Ash.get!(Profile, ana.id, authorize?: false).name =~ "Gómez"
    end
  end

  describe "notes and tasks" do
    test "a blank note is refused with a hint", %{conn: conn} do
      %{view: view, ana: ana} = leader_viewing_ana!(conn)

      view |> element("button", "Agregar una nota") |> render_click()
      view |> form(panel_form(ana), %{kind: "note", body: "   "}) |> render_submit()

      assert render(view) =~ "Escribe algo antes de guardar."
      assert activities(:note) == []
    end

    test "a call can be logged and a reminder created with a due date", %{conn: conn} do
      %{view: view, ana: ana} = leader_viewing_ana!(conn)

      view |> element("button", "Registrar una llamada") |> render_click()

      view
      |> form(panel_form(ana), %{kind: "call", body: "Llamé, contestó su esposo."})
      |> render_submit()

      assert [%{body: "Llamé, contestó su esposo."}] = activities(:call)

      view |> element("button", "Dejar un recordatorio") |> render_click()
      view |> form(panel_form(ana), %{due: "other"}) |> render_change()

      view
      |> form(panel_form(ana), %{
        kind: "task",
        body: "Visitar el sábado",
        due: "other",
        due_on: "2026-12-10"
      })
      |> render_submit()

      assert [%{body: "Visitar el sábado", due_on: ~D[2026-12-10], profile_id: pid}] =
               activities(:task)

      assert pid == ana.id
    end

    test "«Dejar un recordatorio» abre el formulario ya como recordatorio, con atajos de fecha",
         %{conn: conn} do
      %{view: view, ana: ana} = leader_viewing_ana!(conn)

      view |> element("button", "Dejar un recordatorio") |> render_click()

      assert has_element?(view, "#{panel_form(ana)} input[name='kind'][value='task'][checked]")
      assert has_element?(view, "#{panel_form(ana)} input[name='due'][value='saturday']")

      view
      |> form(panel_form(ana), %{kind: "task", body: "Visitar", due: "week"})
      |> render_submit()

      in_a_week = Date.add(SgAdmin.LocalDate.today(), 7)
      assert [%{due_on: ^in_a_week}] = activities(:task)
    end

    test "a visit can be registered for an earlier day, and a note has no day chips", %{
      conn: conn
    } do
      %{view: view, ana: ana} = leader_viewing_ana!(conn)
      three_days_ago = Date.add(SgAdmin.LocalDate.today(), -3)

      view |> element("button", "Registrar una visita") |> render_click()
      assert has_element?(view, "#{panel_form(ana)} input[name='day']")
      view |> form(panel_form(ana), %{day: "other"}) |> render_change()

      view
      |> form(panel_form(ana), %{
        kind: "visit",
        body: "Fui a su casa el domingo.",
        day: "other",
        occurred_on: three_days_ago
      })
      |> render_submit()

      assert [%{occurred_on: ^three_days_ago}] = activities(:visit)

      view |> element("button", "Agregar una nota") |> render_click()
      refute has_element?(view, "#{panel_form(ana)} input[name='day']")
    end

    test "an attempt that did not reach the person reads as such in the timeline", %{conn: conn} do
      %{view: view, ana: ana} = leader_viewing_ana!(conn)

      view |> element("button", "Registrar una llamada") |> render_click()

      view
      |> form(panel_form(ana), %{kind: "call", outcome: "not_reached", body: "Sonó y sonó"})
      |> render_submit()

      assert has_element?(view, "*", "Llamada · no contestó")
      assert has_element?(view, "*", "Sonó y sonó")
      assert [%{outcome: :not_reached}] = activities(:call)
    end

    test "«Registrar una llamada» abre el formulario ya como llamada", %{conn: conn} do
      %{view: view, ana: ana} = leader_viewing_ana!(conn)

      view |> element("button", "Registrar una llamada") |> render_click()

      assert has_element?(view, "#{panel_form(ana)} input[name='kind'][value='call'][checked]")
    end

    test "a pending reminder can be completed from the profile", %{conn: conn} do
      %{view: view, ana: ana} = leader_viewing_ana!(conn)

      view |> element("button", "Dejar un recordatorio") |> render_click()

      view
      |> form(panel_form(ana), %{kind: "task", body: "Visitar el sábado"})
      |> render_submit()

      view |> element("button", "Completar") |> render_click()

      assert [%{status: :done}] = activities(:task)
      refute has_element?(view, "button", "Completar")
    end

    test "a guest reads «invitado» and can be converted to member from the profile", %{
      conn: conn
    } do
      admin = admin_actor()
      group = create_group!(admin, "Grupo A")
      leader = leader_actor(admin, group)
      {_user, leo} = create_person!("Leonel Acosta")

      Membership
      |> Ash.Changeset.for_create(
        :create,
        %{profile_id: leo.id, group_id: group.id, role: :member, kind: :guest},
        actor: admin
      )
      |> Ash.create!()

      {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/profiles/#{leo.id}")

      assert render(view) =~ "Grupo A (invitado)"
      refute render(view) =~ "Grupo A (miembro)"

      view |> element("button", "Convertir a miembro") |> render_click()

      assert render(view) =~ "Grupo A (miembro)"
      refute has_element?(view, "button", "Convertir a miembro")
    end

    test "a reminder assigned to someone outside the leader's scope is refused with a flash",
         %{conn: conn} do
      %{view: view, ana: ana} = leader_viewing_ana!(conn)
      {_user, outsider} = create_person!("Ajeno")

      view |> element("button", "Dejar un recordatorio") |> render_click()

      view
      |> element(panel_form(ana))
      |> render_submit(%{
        "kind" => "task",
        "body" => "Tarea ajena",
        "assigned_to_id" => outsider.id
      })

      assert render(view) =~ "No se pudo crear el recordatorio."
      assert activities(:task) == []
    end
  end

  describe "WhatsApp and Llamar (shared contact panel)" do
    test "tapping them logs a contact for the profile being viewed", %{conn: conn} do
      %{leader: leader, ana: ana} = leader_viewing_ana!(conn)

      Profile
      |> Ash.get!(ana.id, authorize?: false)
      |> Ash.Seed.update!(%{phone: "+5215512345678"})

      {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/profiles/#{ana.id}")

      assert has_element?(
               view,
               "#contact-profile-#{ana.id}-wa[href^='https://wa.me/5215512345678']"
             )

      assert has_element?(view, "#contact-profile-#{ana.id}-call[href='tel:+5215512345678']")

      view |> element("#contact-profile-#{ana.id}-wa") |> render_click()

      assert render(view) =~ "Contacto registrado."
      assert [%{profile_id: pid}] = activities(:message)
      assert pid == ana.id
    end
  end

  describe "follow-up owner" do
    test "a leader can take ownership and then clear it", %{conn: conn} do
      %{view: view, ana: ana, leader: leader} = leader_viewing_ana!(conn)

      leader_profile =
        Ash.read_first!(Profile |> Ash.Query.filter(user_id == ^leader.id), authorize?: false)

      view
      |> form("#follow-up-owner-form", %{owner_id: leader_profile.id})
      |> render_change()

      assert render(view) =~ "Responsable de seguimiento actualizado."
      assert Ash.get!(Profile, ana.id, authorize?: false).follow_up_owner_id == leader_profile.id

      view |> form("#follow-up-owner-form", %{owner_id: ""}) |> render_change()
      assert Ash.get!(Profile, ana.id, authorize?: false).follow_up_owner_id == nil
    end

    test "someone who is not an eligible owner is refused with a flash", %{conn: conn} do
      %{view: view, ana: ana} = leader_viewing_ana!(conn)
      {_user, outsider} = create_person!("Ajeno")

      render_hook(view, "assign_follow_up_owner", %{"owner_id" => outsider.id})

      assert render(view) =~ "No se pudo asignar el responsable."
      assert Ash.get!(Profile, ana.id, authorize?: false).follow_up_owner_id == nil
    end
  end

  describe "household edge cases" do
    test "a blank household name is ignored", %{conn: conn} do
      %{view: view, ana: ana} = leader_viewing_ana!(conn)

      view |> element("button", "+ Agregar a un hogar") |> render_click()
      view |> form("form[phx-submit='create_household']", %{name: "  "}) |> render_submit()

      assert Ash.get!(Profile, ana.id, authorize?: false).household_id == nil
    end

    test "the household role can be set", %{conn: conn} do
      %{ana: ana, leader: leader} = leader_viewing_ana!(conn)

      SgAdmin.Accounts.Household
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Familia Pérez",
          profile_id: ana.id,
          organization_id: SgAdmin.Groups.current_organization!(authorize?: false).id
        },
        actor: leader
      )
      |> Ash.create!()

      {:ok, view, _} = conn |> log_in_user(leader) |> live(~p"/profiles/#{ana.id}")

      view |> form("#household-role-form", %{household_role: "spouse"}) |> render_change()

      assert Ash.get!(Profile, ana.id, authorize?: false).household_role == :spouse
    end
  end
end
