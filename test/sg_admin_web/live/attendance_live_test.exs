defmodule SgAdminWeb.AttendanceLiveTest do
  @moduledoc """
  Covers the main prototype flow per PLAN.md: a group leader takes
  attendance for the current week's meeting of one of their group's tracked
  `Event`s.
  """
  use SgAdminWeb.ConnCase, async: true
  require Ash.Query

  import Phoenix.LiveViewTest

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, GroupType, Membership, Organization}

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp create_group!(actor) do
    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Test Organization"}, actor: actor)
      |> Ash.create!()

    Group
    |> Ash.Changeset.for_create(
      :create,
      %{name: "Grupo A", organization_id: org.id},
      actor: actor
    )
    |> Ash.create!()
  end

  defp reason_id!(group, name) do
    SgAdmin.Groups.list_absence_reasons!(authorize?: false)
    |> Enum.find(&(&1.organization_id == group.organization_id and &1.name == name))
    |> Map.fetch!(:id)
  end

  defp reload_reason(attendance, actor) do
    SgAdmin.Groups.Attendance
    |> Ash.get!(attendance.id, actor: actor, load: [:reason])
  end

  defp create_member!(actor, group, opts \\ []) do
    {name, opts} = Keyword.pop(opts, :name, "Miembro")
    user = Ash.Seed.seed!(User, %{email: "member-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})

    attrs =
      Map.merge(%{profile_id: profile.id, group_id: group.id}, Map.new(opts))

    membership =
      Membership
      |> Ash.Changeset.for_create(:create, attrs, actor: actor)
      |> Ash.create!()

    %{membership | profile: profile}
  end

  defp leader_actor(group) do
    admin = admin_actor()
    user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Lider", user_id: user.id})

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: group.id, profile_id: profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    user
  end

  # A tracked `Event` requires at least one reporting source
  # (`HasReportingSource`). A dummy, unused `GroupType` satisfies that
  # requirement without attaching any extra roster — the organizing group's
  # own members always show up via `AttachOwnGroupAsAttendanceSource`
  # regardless of the declared reporting source.
  defp create_tracked_event!(actor, group, opts \\ []) do
    dummy_type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Sin Uso #{System.unique_integer()}", organization_id: group.organization_id},
        actor: actor
      )
      |> Ash.create!()

    attrs =
      Map.merge(
        %{
          group_id: group.id,
          is_recurring?: true,
          tracks_attendance?: true,
          reporting_group_type_id: dummy_type.id,
          weekday: SgAdmin.LocalDate.today() |> Date.day_of_week()
        },
        Map.new(opts)
      )

    SgAdmin.Groups.Event
    |> Ash.Changeset.for_create(:create, attrs, actor: actor)
    |> Ash.create!()
  end

  test "a group leader can take attendance for the current week", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    member = create_member!(admin, group)
    leader = leader_actor(group)
    event = create_tracked_event!(admin, group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/events/#{event.id}/attendance")

    assert has_element?(view, "a[href^=\'/profiles/\']", member.profile.name)

    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(profile_id == ^member.profile_id)
      |> Ash.read!(actor: admin)

    assert attendance.status == :unmarked

    view
    |> element("#roster button[phx-value-id='#{attendance.id}'][phx-value-status='present']")
    |> render_click()

    updated =
      SgAdmin.Groups.Attendance
      |> Ash.get!(attendance.id, actor: admin)

    assert updated.status == :present

    view
    |> element("#visitor_count")
    |> render_blur(%{"value" => "3"})

    mag =
      SgAdmin.Groups.MeetingAttendanceGroup
      |> Ash.Query.filter(meeting_id == ^attendance.meeting_id and group_id == ^group.id)
      |> Ash.read_one!(actor: admin)

    assert mag.visitor_count == 3
  end

  test "a guest reads «Invitado desde», not «Miembro desde», in the roster", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    member = create_member!(admin, group)
    leader = leader_actor(group)
    event = create_tracked_event!(admin, group)

    guest_profile = Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Leonel Acosta"})

    SgAdmin.Groups.Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: guest_profile.id, group_id: group.id, role: :member, kind: :guest},
      actor: admin
    )
    |> Ash.create!()

    {:ok, view, _html} =
      conn |> log_in_user(leader) |> live(~p"/events/#{event.id}/attendance")

    assert has_element?(view, "a[href^='/profiles/']", member.profile.name)
    assert render(view) =~ "Invitado desde"
    assert render(view) =~ "Miembro desde"
  end

  test "the visitor count field is hidden when the event does not allow visitors", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    create_member!(admin, group)
    leader = leader_actor(group)
    event = create_tracked_event!(admin, group, allow_visitors?: false)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/events/#{event.id}/attendance")

    refute has_element?(view, "#visitor_count")
    refute has_element?(view, "button[phx-click='adjust_visitor_count']")
  end

  test "marking a member absent then picking a reason promotes the row to justified", %{
    conn: conn
  } do
    admin = admin_actor()
    group = create_group!(admin)
    member = create_member!(admin, group)
    leader = leader_actor(group)
    event = create_tracked_event!(admin, group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/events/#{event.id}/attendance")

    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(profile_id == ^member.profile_id)
      |> Ash.read!(actor: admin)

    # No reason form until the row is marked absent.
    refute has_element?(view, "#reason_form_#{attendance.id}")

    view
    |> element("#roster button[phx-value-id='#{attendance.id}'][phx-value-status='absent']")
    |> render_click()

    assert SgAdmin.Groups.Attendance |> Ash.get!(attendance.id, actor: admin) |> Map.get(:status) ==
             :absent

    view
    |> form("#reason_form_#{attendance.id}", %{"reason" => reason_id!(group, "Enfermedad")})
    |> render_change()

    updated = reload_reason(attendance, admin)
    assert updated.status == :justified
    assert updated.reason.name == "Enfermedad"

    view
    |> form("#reason_form_#{attendance.id}", %{"reason" => reason_id!(group, "Otro")})
    |> render_change()

    view
    |> element("input[phx-blur='set_absence_reason_note'][phx-value-id='#{attendance.id}']")
    |> render_blur(%{"id" => attendance.id, "value" => "Se mudó de ciudad"})

    updated = reload_reason(attendance, admin)
    assert updated.reason.name == "Otro"
    assert updated.absence_reason_note == "Se mudó de ciudad"

    # Clearing the reason drops it back to a plain absence.
    view
    |> form("#reason_form_#{attendance.id}", %{"reason" => ""})
    |> render_change()

    updated = SgAdmin.Groups.Attendance |> Ash.get!(attendance.id, actor: admin)
    assert updated.status == :absent
    assert is_nil(updated.absence_reason_id)
  end

  test "the mobile reason sheet opens on absent and justifies via a reason button", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    member = create_member!(admin, group, name: "Camila Restrepo")
    leader = leader_actor(group)
    event = create_tracked_event!(admin, group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/events/#{event.id}/attendance")

    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(profile_id == ^member.profile_id)
      |> Ash.read!(actor: admin)

    refute render(view) =~ "¿Sabes por qué faltó"

    view
    |> element(
      "#roster-mobile button[phx-value-id='#{attendance.id}'][phx-value-status='absent']"
    )
    |> render_click()

    assert render(view) =~ "¿Sabes por qué faltó Camila?"

    view
    |> element(
      "button[phx-click='pick_reason'][phx-value-reason='#{reason_id!(group, "Enfermedad")}']"
    )
    |> render_click()

    updated = reload_reason(attendance, admin)
    assert updated.status == :justified
    assert updated.reason.name == "Enfermedad"
    refute render(view) =~ "¿Sabes por qué faltó"
  end

  test "each person's status buttons say Presente / Ausente in words, not just color", %{
    conn: conn
  } do
    admin = admin_actor()
    group = create_group!(admin)
    member = create_member!(admin, group, name: "Con Palabras")
    leader = leader_actor(group)
    event = create_tracked_event!(admin, group)

    {:ok, view, _html} = conn |> log_in_user(leader) |> live(~p"/events/#{event.id}/attendance")

    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(profile_id == ^member.profile.id)
      |> Ash.read!(actor: admin)

    for {status, word} <- [{"present", "Presente"}, {"absent", "Ausente"}] do
      assert has_element?(
               view,
               "#roster button[phx-value-id='#{attendance.id}'][phx-value-status='#{status}']",
               word
             )
    end
  end

  test "'todos presentes' marks only the still-unmarked rows", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    present_member = create_member!(admin, group, name: "Ya Presente")
    absent_member = create_member!(admin, group, name: "Ya Ausente")
    pending_member = create_member!(admin, group, name: "Sin Marcar")
    leader = leader_actor(group)
    event = create_tracked_event!(admin, group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/events/#{event.id}/attendance")

    by_profile = fn profile_id ->
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(profile_id == ^profile_id)
      |> Ash.read!(actor: admin)
      |> hd()
    end

    a_absent = by_profile.(absent_member.profile.id)

    view
    |> element("#roster button[phx-value-id='#{a_absent.id}'][phx-value-status='absent']")
    |> render_click()

    view |> element("button", "Todos presentes") |> render_click()

    assert by_profile.(pending_member.profile.id).status == :present
    assert by_profile.(present_member.profile.id).status == :present
    assert by_profile.(absent_member.profile.id).status == :absent
  end

  test "the on-behalf banner shows for a supervisor but not the group's own leader", %{conn: conn} do
    admin = admin_actor()
    org = Ash.Seed.seed!(Organization, %{name: "Iglesia #{System.unique_integer()}"})

    small_type =
      GroupType
      |> Ash.Changeset.for_create(:create, %{name: "Grupo pequeño", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    parent_network =
      Group
      |> Ash.Changeset.for_create(:create, %{name: "Red Norte", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Los Olivos",
          organization_id: org.id,
          parent_id: parent_network.id,
          group_type_id: small_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    create_member!(admin, group)
    group_leader = leader_actor(group)
    parent_network_leader = leader_actor(parent_network)
    event = create_tracked_event!(admin, group)

    {:ok, own_view, _} =
      conn |> log_in_user(group_leader) |> live(~p"/events/#{event.id}/attendance")

    refute render(own_view) =~ "Estás marcando en nombre de"

    {:ok, sup_view, _} =
      conn |> log_in_user(parent_network_leader) |> live(~p"/groups/#{group.id}/attendance")

    assert render(sup_view) =~ "Estás marcando en nombre de"
    assert has_element?(sup_view, "strong", "Lider")
  end

  test "a leader can attach another group to the meeting and see attendances for both", %{
    conn: conn
  } do
    admin = admin_actor()
    service = create_group!(admin)
    leader = leader_actor(service)
    event = create_tracked_event!(admin, service)

    org_id = service.organization_id

    mentoring_group =
      SgAdmin.Groups.Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoria", organization_id: org_id},
        actor: admin
      )
      |> Ash.create!()

    mentoring_group_member = create_member!(admin, mentoring_group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/events/#{event.id}/attendance")

    refute has_element?(view, "a[href^=\'/profiles/\']", mentoring_group_member.profile.name)

    view
    |> form("form[phx-submit='attach_group']", %{"group_id" => mentoring_group.id})
    |> render_submit()

    assert has_element?(view, "a[href^=\'/profiles/\']", mentoring_group_member.profile.name)
    assert has_element?(view, "li", "Mentoria")

    attached =
      SgAdmin.Groups.MeetingAttendanceGroup
      |> Ash.Query.filter(group_id == ^mentoring_group.id)
      |> Ash.read!(actor: admin)

    assert [meeting_attendance_group] = attached

    view
    |> element("button[phx-click='detach_group'][phx-value-id='#{meeting_attendance_group.id}']")
    |> render_click()

    refute has_element?(view, "li", "Mentoria")

    assert SgAdmin.Groups.MeetingAttendanceGroup
           |> Ash.get!(meeting_attendance_group.id, actor: admin, not_found_error?: false) == nil
  end

  test "a mentor visiting their own group's page lands on the shared meeting, seeing only their roster",
       %{conn: conn} do
    admin = admin_actor()
    service = create_group!(admin)
    service_leader = leader_actor(service)
    service_member = create_member!(admin, service, name: "Miembro Culto")
    service_event = create_tracked_event!(admin, service)

    org_id = service.organization_id

    mentoring_group =
      SgAdmin.Groups.Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoria", organization_id: org_id},
        actor: admin
      )
      |> Ash.create!()

    mentor = leader_actor(mentoring_group)
    mentoring_group_member = create_member!(admin, mentoring_group, name: "Miembro Mentoria")

    {:ok, service_view, _html} =
      conn
      |> log_in_user(service_leader)
      |> live(~p"/events/#{service_event.id}/attendance")

    service_view
    |> form("form[phx-submit='attach_group']", %{"group_id" => mentoring_group.id})
    |> render_submit()

    {:ok, mentor_view, _html} =
      conn
      |> log_in_user(mentor)
      |> live(~p"/groups/#{mentoring_group.id}/attendance")

    assert has_element?(
             mentor_view,
             "a[href^=\'/profiles/\']",
             mentoring_group_member.profile.name
           )

    refute has_element?(mentor_view, "a[href^=\'/profiles/\']", service_member.profile.name)
    refute has_element?(mentor_view, "h2", "Grupos que aportan asistencia")
    assert has_element?(mentor_view, "p", mentoring_group.name)

    all_meetings =
      SgAdmin.Groups.Meeting
      |> Ash.Query.filter(group_id == ^mentoring_group.id)
      |> Ash.read!(actor: admin)

    assert all_meetings == []

    assert has_element?(
             service_view,
             "a[href^=\'/profiles/\']",
             mentoring_group_member.profile.name
           )

    assert has_element?(service_view, "a[href^=\'/profiles/\']", service_member.profile.name)
  end

  test "a mentor can mark attendance for their own roster in a meeting organized by another group",
       %{conn: conn} do
    admin = admin_actor()
    service = create_group!(admin)
    service_leader = leader_actor(service)
    service_event = create_tracked_event!(admin, service)

    org_id = service.organization_id

    mentoring_group =
      SgAdmin.Groups.Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoria", organization_id: org_id},
        actor: admin
      )
      |> Ash.create!()

    mentor = leader_actor(mentoring_group)
    mentoring_group_member = create_member!(admin, mentoring_group, name: "Miembro Mentoria")

    {:ok, service_view, _html} =
      conn
      |> log_in_user(service_leader)
      |> live(~p"/events/#{service_event.id}/attendance")

    service_view
    |> form("form[phx-submit='attach_group']", %{"group_id" => mentoring_group.id})
    |> render_submit()

    to = ~p"/events/#{service_event.id}/attendance?viewing_group_id=#{mentoring_group.id}"
    {:ok, mentor_view, _html} = conn |> log_in_user(mentor) |> live(to)

    assert has_element?(
             mentor_view,
             "a[href^=\'/profiles/\']",
             mentoring_group_member.profile.name
           )

    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(profile_id == ^mentoring_group_member.profile_id)
      |> Ash.read!(actor: admin)

    assert attendance.status == :unmarked

    mentor_view
    |> element("#roster button[phx-value-id='#{attendance.id}'][phx-value-status='present']")
    |> render_click()

    updated =
      SgAdmin.Groups.Attendance
      |> Ash.get!(attendance.id, actor: admin)

    assert updated.status == :present
  end

  test "the group switcher only lists attached groups the actor manages", %{conn: conn} do
    admin = admin_actor()
    service = create_group!(admin)
    service_leader = leader_actor(service)
    service_event = create_tracked_event!(admin, service)

    org_id = service.organization_id

    mentoring_group =
      SgAdmin.Groups.Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoria", organization_id: org_id},
        actor: admin
      )
      |> Ash.create!()

    mentor = leader_actor(mentoring_group)

    youth =
      SgAdmin.Groups.Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Jovenes", organization_id: org_id},
        actor: admin
      )
      |> Ash.create!()

    {:ok, service_view, _html} =
      conn
      |> log_in_user(service_leader)
      |> live(~p"/events/#{service_event.id}/attendance")

    service_view
    |> form("form[phx-submit='attach_group']", %{"group_id" => mentoring_group.id})
    |> render_submit()

    service_view
    |> form("form[phx-submit='attach_group']", %{"group_id" => youth.id})
    |> render_submit()

    # The culto leader manages the organizing group plus every group in its
    # ancestor chain, but not Mentoria or Jovenes (unrelated peer groups) —
    # so the switcher should only ever offer Grupo A itself, i.e. not render
    # (there is nothing else the actor could switch to).
    refute has_element?(service_view, "#group-switcher a", youth.name)

    to = ~p"/events/#{service_event.id}/attendance?viewing_group_id=#{mentoring_group.id}"
    {:ok, mentor_view, _html} = conn |> log_in_user(mentor) |> live(to)

    refute has_element?(mentor_view, "#group-switcher a", youth.name)

    admin_to = ~p"/events/#{service_event.id}/attendance?viewing_group_id=#{mentoring_group.id}"
    {:ok, admin_view, _html} = conn |> log_in_user(admin) |> live(admin_to)

    assert has_element?(admin_view, "#group-switcher a", service.name)
    assert has_element?(admin_view, "#group-switcher a", mentoring_group.name)
    assert has_element?(admin_view, "#group-switcher a", youth.name)
  end

  test "clicking a sibling group in the switcher, from the group-first entry, actually switches the group",
       %{conn: conn} do
    admin = admin_actor()
    network = create_group!(admin)
    leader = leader_actor(network)

    org_id = network.organization_id

    los_olivos =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Los Olivos", organization_id: org_id, parent_id: network.id},
        actor: admin
      )
      |> Ash.create!()

    los_robles =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Los Robles", organization_id: org_id, parent_id: network.id},
        actor: admin
      )
      |> Ash.create!()

    create_tracked_event!(admin, los_olivos)

    # `leader` manages both children only recursively, through `network` —
    # this is the group-first entry (`/groups/:id/attendance`), reached e.g.
    # from Miembros/Panel's "Tomar asistencia" link. Attach `los_robles` to
    # the same meeting so it shows up in the switcher (which lists groups
    # reporting to the *current event*, not every group the actor manages —
    # see "the group switcher only lists attached groups the actor manages").
    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{los_olivos.id}/attendance")

    view
    |> form("form[phx-submit='attach_group']", %{"group_id" => los_robles.id})
    |> render_submit()

    assert has_element?(view, "p", "Los Olivos")

    view
    |> element("#group-switcher a", "Los Robles")
    |> render_click()

    assert has_element?(view, "p", "Los Robles")
  end

  test "the group-first entry keeps the group from the route when the URL also carries ?event_id",
       %{conn: conn} do
    admin = admin_actor()
    network = create_group!(admin)
    leader = leader_actor(network)
    org_id = network.organization_id

    [los_olivos, los_robles] =
      for name <- ["Los Olivos", "Los Robles"] do
        Group
        |> Ash.Changeset.for_create(
          :create,
          %{name: name, organization_id: org_id, parent_id: network.id},
          actor: admin
        )
        |> Ash.create!()
      end

    event = create_tracked_event!(admin, los_olivos)
    authed_conn = log_in_user(conn, leader)

    {:ok, setup_view, _html} = live(authed_conn, ~p"/groups/#{los_olivos.id}/attendance")

    setup_view
    |> form("form[phx-submit='attach_group']", %{"group_id" => los_robles.id})
    |> render_submit()

    # The same link `AttendanceEntryLive` builds for each group in its list.
    {:ok, view, _html} =
      live(authed_conn, ~p"/groups/#{los_robles.id}/attendance?event_id=#{event.id}")

    assert has_element?(view, "p", "Los Robles")
    refute has_element?(view, "p", "Los Olivos")
  end

  test "a leader with groups of two different GroupTypes sees the other under 'Otros grupos que lideras' and can jump to it",
       %{conn: conn} do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia #{System.unique_integer()}"},
        actor: admin
      )
      |> Ash.create!()

    mentoring_group_type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoria", organization_id: org.id, allow_root?: true},
        actor: admin
      )
      |> Ash.create!()

    group_small =
      Group
      |> Ash.Changeset.for_create(:create, %{name: "HdC 94", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    mentoring_group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Mentoria del Lider",
          organization_id: org.id,
          group_type_id: mentoring_group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    leader_user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    leader_profile = Ash.Seed.seed!(Profile, %{name: "Lider", user_id: leader_user.id})

    for group <- [group_small, mentoring_group] do
      Membership
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, profile_id: leader_profile.id, role: :leader},
        actor: admin
      )
      |> Ash.create!()
    end

    # Two unrelated events (different `reporting_group_type_id`, no shared
    # ancestor) — Mentoria's own event never attaches Grupo Pequeño's
    # meeting, mirroring "Reunión de Grupos Pequeños" vs. "Celebración".
    create_tracked_event!(admin, group_small)
    create_tracked_event!(admin, mentoring_group)

    authed_conn = log_in_user(conn, leader_user)
    {:ok, view, _html} = live(authed_conn, ~p"/groups/#{group_small.id}/attendance")

    assert has_element?(view, "#group-switcher", "Otros grupos que lideras")
    assert has_element?(view, "#group-switcher a", mentoring_group.name)

    # A cross-context row (different event/entry) always does a full
    # `navigate`, not a `patch` — see `GroupSwitcher.row_kind/2`.
    {:ok, mentoring_group_view, _html} =
      view
      |> element("#group-switcher a", mentoring_group.name)
      |> render_click()
      |> follow_redirect(authed_conn)

    assert has_element?(mentoring_group_view, "p", "Mentoria del Lider")
  end

  test "jumping to another group from the event-first entry actually switches, instead of silently staying put",
       %{conn: conn} do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia #{System.unique_integer()}"},
        actor: admin
      )
      |> Ash.create!()

    mentoring_group_type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoria", organization_id: org.id, allow_root?: true},
        actor: admin
      )
      |> Ash.create!()

    group_small =
      Group
      |> Ash.Changeset.for_create(:create, %{name: "HdC 94", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    mentoring_group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Mentoria del Lider",
          organization_id: org.id,
          group_type_id: mentoring_group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    leader_user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    leader_profile = Ash.Seed.seed!(Profile, %{name: "Lider", user_id: leader_user.id})

    for group <- [group_small, mentoring_group] do
      Membership
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, profile_id: leader_profile.id, role: :leader},
        actor: admin
      )
      |> Ash.create!()
    end

    event = create_tracked_event!(admin, group_small)
    create_tracked_event!(admin, mentoring_group)

    # Event-first entry (`/events/:event_id/attendance`), not group-first —
    # `socket.assigns.entry` is `:event` here, so a `patch` to
    # `/groups/:id/attendance` would leave it stuck reading
    # `viewing_group_id` (absent from that URL) instead of `id`, silently
    # re-rendering the same event's default group. `kind: :navigate` avoids
    # that by remounting fresh for the target URL.
    authed_conn = log_in_user(conn, leader_user)
    {:ok, view, _html} = live(authed_conn, ~p"/events/#{event.id}/attendance")

    assert has_element?(view, "#group-switcher a", mentoring_group.name)

    {:ok, mentoring_group_view, _html} =
      view
      |> element("#group-switcher a", mentoring_group.name)
      |> render_click()
      |> follow_redirect(authed_conn)

    assert has_element?(mentoring_group_view, "p", "Mentoria del Lider")
  end

  test "an umbrella group (Red/Zona) the leader manages with no attendance event of its own doesn't clutter 'Otros grupos que lideras'",
       %{conn: conn} do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia #{System.unique_integer()}"},
        actor: admin
      )
      |> Ash.create!()

    parent_network_type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Red", organization_id: org.id, allow_root?: true},
        actor: admin
      )
      |> Ash.create!()

    # No `Event` anywhere reports to `red_type` — this umbrella never takes
    # its own attendance, only its descendant small groups do.
    parent_network =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Red Neftalí", organization_id: org.id, group_type_id: parent_network_type.id},
        actor: admin
      )
      |> Ash.create!()

    group_small =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "HdC 94", organization_id: org.id, parent_id: parent_network.id},
        actor: admin
      )
      |> Ash.create!()

    leader_user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    leader_profile = Ash.Seed.seed!(Profile, %{name: "Lider", user_id: leader_user.id})

    # The leader is a literal `leader` Membership on both the small group and
    # the Red above it (common in this app's hierarchy — a network leader
    # holds a direct leadership row at more than one level).
    for group <- [group_small, parent_network] do
      Membership
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, profile_id: leader_profile.id, role: :leader},
        actor: admin
      )
      |> Ash.create!()
    end

    create_tracked_event!(admin, group_small)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader_user)
      |> live(~p"/groups/#{group_small.id}/attendance")

    refute has_element?(view, "#group-switcher", "Otros grupos que lideras")
    refute has_element?(view, "#group-switcher a", parent_network.name)
  end

  test "a network coordinator sees the network's attendance-taking descendant groups grouped under its name",
       %{conn: conn} do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia #{System.unique_integer()}"},
        actor: admin
      )
      |> Ash.create!()

    mentoring_group_type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Mentoria", organization_id: org.id, allow_root?: true},
        actor: admin
      )
      |> Ash.create!()

    parent_network_type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Red", organization_id: org.id, allow_root?: true},
        actor: admin
      )
      |> Ash.create!()

    mentoring_group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Mentoria de la Coordinadora",
          organization_id: org.id,
          group_type_id: mentoring_group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    parent_network =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Hogares de Companerismo",
          organization_id: org.id,
          group_type_id: parent_network_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    hdc_94 =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "HdC 94", organization_id: org.id, parent_id: parent_network.id},
        actor: admin
      )
      |> Ash.create!()

    hdc_95 =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "HdC 95", organization_id: org.id, parent_id: parent_network.id},
        actor: admin
      )
      |> Ash.create!()

    coordinator_user =
      Ash.Seed.seed!(User, %{email: "coord-#{System.unique_integer()}@example.com"})

    coordinator_profile =
      Ash.Seed.seed!(Profile, %{name: "Coordinadora", user_id: coordinator_user.id})

    # A `leader` Membership on her own mentoring group, plus a `coordinator`
    # Membership on the Red above the small groups — she doesn't lead HdC 94
    # or HdC 95 directly, only the network they belong to.
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: mentoring_group.id, profile_id: coordinator_profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: parent_network.id, profile_id: coordinator_profile.id, role: :coordinator},
      actor: admin
    )
    |> Ash.create!()

    create_tracked_event!(admin, mentoring_group)
    create_tracked_event!(admin, hdc_94)
    create_tracked_event!(admin, hdc_95)

    authed_conn = log_in_user(conn, coordinator_user)
    {:ok, view, _html} = live(authed_conn, ~p"/groups/#{mentoring_group.id}/attendance")

    # The Red itself never takes attendance — it shows up only as the
    # grouping label, not as a clickable row.
    refute has_element?(view, "#group-switcher a", parent_network.name)
    assert has_element?(view, "#group-switcher", parent_network.name)
    assert has_element?(view, "#group-switcher a", hdc_94.name)
    assert has_element?(view, "#group-switcher a", hdc_95.name)

    # A cross-context row (different event/entry) always does a full
    # `navigate`, not a `patch` — see `GroupSwitcher.row_kind/2`.
    {:ok, hdc_94_view, _html} =
      view
      |> element("#group-switcher a", hdc_94.name)
      |> render_click()
      |> follow_redirect(authed_conn)

    assert has_element?(hdc_94_view, "p", "HdC 94")
  end

  test "visiting a past week with no meeting shows an empty state instead of auto-creating one",
       %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    leader = leader_actor(group)
    event = create_tracked_event!(admin, group)

    past_week =
      SgAdmin.LocalDate.today() |> Date.add(-30) |> Date.beginning_of_week() |> Date.to_iso8601()

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/events/#{event.id}/attendance?week=#{past_week}")

    assert has_element?(view, "p", "No hay una reunión para esta semana todavía.")

    all_meetings =
      SgAdmin.Groups.Meeting |> Ash.Query.filter(group_id == ^group.id) |> Ash.read!(actor: admin)

    assert all_meetings == []
  end

  test "a leader can manually create a one-off meeting for a past week", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    member = create_member!(admin, group)
    leader = leader_actor(group)
    event = create_tracked_event!(admin, group)

    past_week = SgAdmin.LocalDate.today() |> Date.add(-30) |> Date.beginning_of_week()
    past_week_string = Date.to_iso8601(past_week)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/events/#{event.id}/attendance?week=#{past_week_string}")

    view
    |> element("button[phx-click='create_meeting_for_week']")
    |> render_click()

    refute has_element?(view, "p", "No hay una reunión para esta semana todavía.")
    assert has_element?(view, "a[href^=\'/profiles/\']", member.profile.name)

    [meeting] =
      SgAdmin.Groups.Meeting |> Ash.Query.filter(group_id == ^group.id) |> Ash.read!(actor: admin)

    assert meeting.week_date == past_week
  end

  test "the manually-created meeting auto-attaches descendants matching the event's reporting group type",
       %{conn: conn} do
    admin = admin_actor()

    org =
      SgAdmin.Groups.Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    mentoring_group_type =
      SgAdmin.Groups.GroupType
      |> Ash.Changeset.for_create(:create, %{name: "Mentoria", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    service =
      SgAdmin.Groups.Group
      |> Ash.Changeset.for_create(:create, %{name: "Culto", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    mentoring_group =
      SgAdmin.Groups.Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Mentoria A",
          organization_id: org.id,
          parent_id: service.id,
          group_type_id: mentoring_group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    leader = leader_actor(service)

    event =
      create_tracked_event!(admin, service,
        reporting_group_type_id: mentoring_group_type.id,
        weekday: 1
      )

    past_week =
      SgAdmin.LocalDate.today() |> Date.add(-30) |> Date.beginning_of_week() |> Date.to_iso8601()

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/events/#{event.id}/attendance?week=#{past_week}")

    view
    |> element("button[phx-click='create_meeting_for_week']")
    |> render_click()

    [meeting] =
      SgAdmin.Groups.Meeting
      |> Ash.Query.filter(group_id == ^service.id)
      |> Ash.read!(actor: admin)

    attached_group_ids =
      SgAdmin.Groups.MeetingAttendanceGroup
      |> Ash.Query.filter(meeting_id == ^meeting.id)
      |> Ash.read!(actor: admin)
      |> Enum.map(& &1.group_id)

    assert mentoring_group.id in attached_group_ids
  end

  test "prev/next week navigation changes the displayed date without creating meetings for weeks not visited",
       %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    leader = leader_actor(group)
    event = create_tracked_event!(admin, group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/events/#{event.id}/attendance")

    view
    |> element("a", "‹")
    |> render_click()

    assert has_element?(view, "p", "No hay una reunión para esta semana todavía.")

    all_meetings =
      SgAdmin.Groups.Meeting |> Ash.Query.filter(group_id == ^group.id) |> Ash.read!(actor: admin)

    assert length(all_meetings) == 1
  end

  test "a group with no tracked events shows an empty state at /groups/:id/attendance", %{
    conn: conn
  } do
    admin = admin_actor()
    group = create_group!(admin)
    leader = leader_actor(group)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/attendance")

    assert has_element?(
             view,
             "p",
             "Este grupo todavía no tiene ningún evento con seguimiento de asistencia."
           )
  end

  test "tapping the selected status again unmarks the row", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    member = create_member!(admin, group)
    leader = leader_actor(group)
    _event = create_tracked_event!(admin, group, title: "Culto")

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/attendance")

    [attendance] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(profile_id == ^member.profile_id)
      |> Ash.read!(actor: admin)

    present = "#roster button[phx-value-id='#{attendance.id}'][phx-value-status='present']"

    view |> element(present) |> render_click()
    assert Ash.get!(SgAdmin.Groups.Attendance, attendance.id, actor: admin).status == :present

    view |> element(present) |> render_click()
    reloaded = Ash.get!(SgAdmin.Groups.Attendance, attendance.id, actor: admin)
    assert reloaded.status == :unmarked
    assert is_nil(reloaded.marked_at)
  end

  test "the bottom dock holds «Todos presentes» and a menu with the less frequent actions",
       %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    _member = create_member!(admin, group)
    leader = leader_actor(group)
    _event = create_tracked_event!(admin, group, title: "Culto")

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/attendance")

    assert has_element?(view, "#attendance-dock button", "Todos presentes")
    assert has_element?(view, "#attendance-menu a[href='/groups/#{group.id}/dashboard']")
    assert has_element?(view, "#attendance-menu a[href='/groups/#{group.id}/members']")
    assert has_element?(view, "#attendance-dock a[href='/groups/#{group.id}/members?add=1']")
    assert has_element?(view, "#attendance-menu button[phx-click='skip_meeting']")

    view |> element("button", "Todos presentes") |> render_click()

    assert has_element?(view, "#attendance-menu button[phx-click='skip_meeting']")

    refute has_element?(view, "#attendance-dock button", "Todos presentes")
    assert has_element?(view, "#attendance-dock", "Todos marcados")
  end

  test "a group with one tracked event renders that event's roster directly", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    member = create_member!(admin, group)
    leader = leader_actor(group)
    event = create_tracked_event!(admin, group, title: "Culto")

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/attendance")

    assert has_element?(view, "h1", event.title)
    assert has_element?(view, "a[href^=\'/profiles/\']", member.profile.name)
    # one event: nothing to switch to, so no selector at all
    refute has_element?(view, "#pick_event_form")
  end

  test "a group with two tracked events shows an event select in the header", %{conn: conn} do
    admin = admin_actor()
    group = create_group!(admin)
    leader = leader_actor(group)

    _event_a = create_tracked_event!(admin, group, title: "Culto", weekday: 7)
    _event_b = create_tracked_event!(admin, group, title: "Oración", weekday: 3)

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(~p"/groups/#{group.id}/attendance")

    assert has_element?(view, "#pick_event_form select option", "Culto")
    assert has_element?(view, "#pick_event_form select option", "Oración")
  end

  test "an admin visiting an organization-scoped event's attendance page for the first time gets a meeting generated on demand",
       %{conn: conn} do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    mentoring_group_type =
      GroupType
      |> Ash.Changeset.for_create(:create, %{name: "Mentoria", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    network =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Red Norte", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    mentoring_group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Mentoria A",
          organization_id: org.id,
          parent_id: network.id,
          group_type_id: mentoring_group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    member = create_member!(admin, mentoring_group)

    event =
      SgAdmin.Groups.Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          organization_id: org.id,
          is_recurring?: true,
          tracks_attendance?: true,
          reporting_group_type_id: mentoring_group_type.id,
          weekday: SgAdmin.LocalDate.today() |> Date.day_of_week()
        },
        actor: admin
      )
      |> Ash.create!()

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/events/#{event.id}/attendance")

    refute has_element?(
             view,
             "p",
             "Este evento todavía no tiene grupos adjuntos para tomar asistencia."
           )

    assert has_element?(view, "a[href^=\'/profiles/\']", member.profile.name)

    [meeting] =
      SgAdmin.Groups.Meeting
      |> Ash.Query.filter(organization_id == ^org.id)
      |> Ash.read!(actor: admin)

    assert meeting.event_id == event.id
  end

  test "an admin can backfill a past week's organization-wide meeting the daily trigger missed",
       %{conn: conn} do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    mentoring_group_type =
      GroupType
      |> Ash.Changeset.for_create(:create, %{name: "Mentoria", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    network =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Red Norte", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    mentoring_group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Mentoria A",
          organization_id: org.id,
          parent_id: network.id,
          group_type_id: mentoring_group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    member = create_member!(admin, mentoring_group)

    event =
      SgAdmin.Groups.Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          organization_id: org.id,
          is_recurring?: true,
          tracks_attendance?: true,
          reporting_group_type_id: mentoring_group_type.id,
          weekday: SgAdmin.LocalDate.today() |> Date.day_of_week()
        },
        actor: admin
      )
      |> Ash.create!()

    past_week =
      SgAdmin.LocalDate.today() |> Date.add(-30) |> Date.beginning_of_week() |> Date.to_iso8601()

    {:ok, view, _html} =
      conn
      |> log_in_user(admin)
      |> live(
        ~p"/events/#{event.id}/attendance?week=#{past_week}&viewing_group_id=#{mentoring_group.id}"
      )

    refute has_element?(view, "a[href^=\'/profiles/\']", member.profile.name)

    view
    |> element("button[phx-click='create_meeting_for_week']")
    |> render_click()

    assert has_element?(view, "a[href^=\'/profiles/\']", member.profile.name)

    [meeting] =
      SgAdmin.Groups.Meeting
      |> Ash.Query.filter(organization_id == ^org.id)
      |> Ash.read!(actor: admin)

    assert meeting.week_date == Date.from_iso8601!(past_week)
    assert is_nil(meeting.group_id)
  end

  test "a leaf-group leader cannot spin up an organization-wide combined meeting and become organizer of unrelated groups",
       %{conn: conn} do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    small_group_type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Grupo pequeño", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    parent_network_north =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Red Norte", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    parent_network_sur =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Red Sur", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    los_olivos =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Los Olivos",
          organization_id: org.id,
          parent_id: parent_network_north.id,
          group_type_id: small_group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    las_higueras =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Las Higueras",
          organization_id: org.id,
          parent_id: parent_network_sur.id,
          group_type_id: small_group_type.id
        },
        actor: admin
      )
      |> Ash.create!()

    leader = leader_actor(los_olivos)
    other_member = create_member!(admin, las_higueras, name: "Miembro Higueras")

    event =
      SgAdmin.Groups.Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          organization_id: org.id,
          is_recurring?: true,
          tracks_attendance?: true,
          reporting_group_type_id: small_group_type.id,
          weekday: SgAdmin.LocalDate.today() |> Date.day_of_week()
        },
        actor: admin
      )
      |> Ash.create!()

    past_week =
      SgAdmin.LocalDate.today() |> Date.add(-30) |> Date.beginning_of_week() |> Date.to_iso8601()

    {:ok, view, _html} =
      conn
      |> log_in_user(leader)
      |> live(
        ~p"/events/#{event.id}/attendance?week=#{past_week}&viewing_group_id=#{los_olivos.id}"
      )

    refute has_element?(view, "button", "Crear reunión para esta fecha")

    # Even if triggered directly (bypassing the now-hidden button), the leaf
    # leader can't manufacture an org-wide meeting and become "organizer"
    # of every other small group's roster.
    render_click(view, "create_meeting_for_week", %{})

    refute has_element?(view, "a[href^=\'/profiles/\']", other_member.profile.name)
    refute has_element?(view, "button", "Grupos adjuntos")

    assert SgAdmin.Groups.Meeting
           |> Ash.Query.filter(organization_id == ^org.id)
           |> Ash.read!(actor: admin) == []
  end

  test "each sidebar group's Listo/Sin marcar tag reflects its own roster, not the selected group's",
       %{conn: conn} do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    mentoring_group_type =
      GroupType
      |> Ash.Changeset.for_create(:create, %{name: "Mentoria", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    network =
      Group
      |> Ash.Changeset.for_create(:create, %{name: "Red Norte", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    make_mentoring_group = fn name ->
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: name,
          organization_id: org.id,
          parent_id: network.id,
          group_type_id: mentoring_group_type.id
        },
        actor: admin
      )
      |> Ash.create!()
    end

    mentoring_group_a = make_mentoring_group.("Mentoria A")
    mentoring_group_b = make_mentoring_group.("Mentoria B")
    member_a = create_member!(admin, mentoring_group_a, name: "Miembro A")
    create_member!(admin, mentoring_group_b, name: "Miembro B")

    event =
      SgAdmin.Groups.Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          organization_id: org.id,
          is_recurring?: true,
          tracks_attendance?: true,
          reporting_group_type_id: mentoring_group_type.id,
          weekday: SgAdmin.LocalDate.today() |> Date.day_of_week()
        },
        actor: admin
      )
      |> Ash.create!()

    # Mark Mentoria A fully, from A's own view.
    a_to = ~p"/events/#{event.id}/attendance?viewing_group_id=#{mentoring_group_a.id}"
    {:ok, view_a, _html} = conn |> log_in_user(admin) |> live(a_to)

    [attendance_a] =
      SgAdmin.Groups.Attendance
      |> Ash.Query.filter(profile_id == ^member_a.profile_id)
      |> Ash.read!(actor: admin)

    view_a
    |> element("#roster button[phx-value-id='#{attendance_a.id}'][phx-value-status='present']")
    |> render_click()

    # From Mentoria B's view, A's tag must still read "Listo" and B's "Sin marcar".
    b_to = ~p"/events/#{event.id}/attendance?viewing_group_id=#{mentoring_group_b.id}"
    {:ok, view_b, _html} = conn |> log_in_user(admin) |> live(b_to)

    assert view_b |> element("#group-switcher a", "Mentoria A") |> render() =~ "Listo"
    assert view_b |> element("#group-switcher a", "Mentoria B") |> render() =~ "Sin marcar"
  end

  test "a group marked «No hubo reunión» reads «Sin reunión» in the sidebar, for itself and for its siblings",
       %{conn: conn} do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: admin)
      |> Ash.create!()

    type =
      GroupType
      |> Ash.Changeset.for_create(:create, %{name: "Mentoria", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    network =
      Group
      |> Ash.Changeset.for_create(:create, %{name: "Red Norte", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    [group_a, group_b] =
      for name <- ["Mentoria A", "Mentoria B"] do
        group =
          Group
          |> Ash.Changeset.for_create(
            :create,
            %{name: name, organization_id: org.id, parent_id: network.id, group_type_id: type.id},
            actor: admin
          )
          |> Ash.create!()

        create_member!(admin, group, name: "Miembro #{name}")
        group
      end

    event =
      SgAdmin.Groups.Event
      |> Ash.Changeset.for_create(
        :create,
        %{
          organization_id: org.id,
          is_recurring?: true,
          tracks_attendance?: true,
          reporting_group_type_id: type.id,
          weekday: SgAdmin.LocalDate.today() |> Date.day_of_week()
        },
        actor: admin
      )
      |> Ash.create!()

    {:ok, view_a, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/events/#{event.id}/attendance?viewing_group_id=#{group_a.id}")

    view_a |> element("button[phx-click='skip_meeting']") |> render_click()

    assert view_a |> element("#group-switcher a", "Mentoria A") |> render() =~ "Sin reunión"

    {:ok, view_b, _html} =
      conn
      |> log_in_user(admin)
      |> live(~p"/events/#{event.id}/attendance?viewing_group_id=#{group_b.id}")

    assert view_b |> element("#group-switcher a", "Mentoria A") |> render() =~ "Sin reunión"
    assert view_b |> element("#group-switcher a", "Mentoria B") |> render() =~ "Sin marcar"
  end

  test "a leader with no groups sees an empty state on the home page", %{conn: conn} do
    user = Ash.Seed.seed!(User, %{email: "noleader-#{System.unique_integer()}@example.com"})
    Ash.Seed.seed!(Profile, %{name: "Sin Grupo", user_id: user.id})

    {:ok, _view, html} =
      conn
      |> log_in_user(user)
      |> live(~p"/")

    assert html =~ "No lideras ningún grupo"
  end

  # Regression guard for the N+1 fixed in `ActorManagesMembershipGroup`:
  # loading the roster reads `Membership` from several independent places
  # (the group's leader name, the sidebar/progress leader names, the
  # six-week history report...), and each read is authorized by that check,
  # which walks the actor's led group plus every descendant (one query per
  # hierarchy level). Without memoizing that walk once and reusing it via
  # `context:`, it re-runs from scratch on every one of those reads.
  #
  # `live/2` mounts this LiveView twice (a static render, then a connected
  # one over the simulated socket — mirroring a real browser's initial GET
  # followed by the JS websocket reconnect), and each is an independent
  # process with nothing to share, so the walk legitimately runs once per
  # mount — 2 total here — not once per mount. If the per-mount memoization
  # regresses, each of the ~3 Membership read sites would re-run it within
  # the *same* mount too, well above 2.
  test "taking attendance walks the group hierarchy once per mount, not once per Membership read",
       %{conn: conn} do
    admin = admin_actor()
    org = Ash.Seed.seed!(Organization, %{name: "Iglesia #{System.unique_integer()}"})

    service =
      Group
      |> Ash.Changeset.for_create(:create, %{name: "Culto", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    _parent_network =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Red Norte", organization_id: org.id, parent_id: service.id},
        actor: admin
      )
      |> Ash.create!()

    leader_user = Ash.Seed.seed!(User, %{email: "leader-#{System.unique_integer()}@example.com"})
    leader_profile = Ash.Seed.seed!(Profile, %{name: "Lider", user_id: leader_user.id})

    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{group_id: service.id, profile_id: leader_profile.id, role: :leader},
      actor: admin
    )
    |> Ash.create!()

    create_member!(admin, service)
    event = create_tracked_event!(admin, service)

    :telemetry.detach(:attendance_live_test_hierarchy_walk)
    {:ok, leader_profile_binary_id} = Ecto.UUID.dump(leader_profile.id)

    :telemetry.attach(
      :attendance_live_test_hierarchy_walk,
      [:sg_admin, :repo, :query],
      fn _event, _measurements, metadata, %{test: test_pid, profile_id: profile_id} ->
        # Distinguishes `managed_group_ids/2`'s own seed query (the only one
        # that selects `group_id` rows) from unrelated queries that also bind
        # this profile's id, like the `can_take_attendance?` `on_mount`
        # hook's `exists?` check (`SELECT TRUE ... LIMIT 1`) — both match on
        # `:source` and `profile_id` alone.
        if metadata[:source] == "memberships" and profile_id in (metadata[:params] || []) and
             String.contains?(metadata[:query] || "", ~s(m0."group_id")) do
          send(test_pid, :hierarchy_walk_seed_query)
        end
      end,
      %{test: self(), profile_id: leader_profile_binary_id}
    )

    on_exit(fn -> :telemetry.detach(:attendance_live_test_hierarchy_walk) end)

    {:ok, _view, _html} =
      conn
      |> log_in_user(leader_user)
      |> live(~p"/groups/#{service.id}/attendance?event_id=#{event.id}")

    seed_query_count =
      Stream.repeatedly(fn ->
        receive do
          :hierarchy_walk_seed_query -> :hit
        after
          0 -> nil
        end
      end)
      |> Enum.take_while(&(&1 == :hit))
      |> length()

    assert seed_query_count == 2,
           "expected the group-hierarchy walk to run exactly once per mount (2 mounts), ran #{seed_query_count} times"
  end
end
