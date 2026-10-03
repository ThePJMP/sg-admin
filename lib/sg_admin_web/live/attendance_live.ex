defmodule SgAdminWeb.AttendanceLive do
  use SgAdminWeb, :live_view
  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup
  alias SgAdminWeb.Components.GroupSwitcher
  alias SgAdmin.Groups.EventScope
  alias SgAdminWeb.Helpers.GroupTrackedEvents

  # Event-first entry (`/events/:event_id/attendance`): the event is fixed by
  # the route, the group comes from `?viewing_group_id`. Reached from an
  # event's dashboard.
  def mount(%{"event_id" => event_id}, _session, socket) do
    actor = socket.assigns.current_user
    event = Groups.get_event!(event_id, actor: actor, load: [group: [:parent], organization: []])

    {:ok,
     assign(socket,
       entry: :event,
       event: event,
       events: [event],
       attachable_group_id: nil,
       reason_sheet_for: nil,
       group_switcher_open: false
     )}
  end

  # Group-first entry (`/groups/:id/attendance`): the group is fixed by the
  # route, the event is picked from a `<select>` in the header (query param
  # `?event_id`, defaulting to the first applicable one). `resolve/2` also
  # generates and attaches this week's shared `Meeting`s on demand.
  def mount(%{"id" => group_id}, _session, socket) do
    actor = socket.assigns.current_user
    group = Groups.get_group!(group_id, actor: actor, load: [:parent, :group_type])
    {events, shared_event_ids} = GroupTrackedEvents.resolve(group, actor)

    {:ok,
     assign(socket,
       entry: :group,
       group: group,
       events: events,
       shared_event_ids: shared_event_ids,
       attachable_group_id: nil,
       reason_sheet_for: nil,
       group_switcher_open: false
     )}
  end

  def handle_params(params, _uri, socket) do
    actor = socket.assigns.current_user
    {event, group} = resolve_event_and_group(socket.assigns.entry, params, socket, actor)

    handle_params_with_group(
      group,
      event,
      event && event.id,
      params,
      actor,
      assign(socket, group_switcher_open: false)
    )
  end

  defp resolve_event_and_group(:event, params, socket, actor) do
    event = socket.assigns.event

    group =
      case params["viewing_group_id"] do
        nil ->
          default_viewing_group(event, actor)

        viewing_group_id ->
          Groups.get_group!(viewing_group_id, actor: actor, load: [:parent, :group_type])
      end

    {event, group}
  end

  # `params["id"]` changes when the group switcher patches to a sibling
  # group (`attendance_path/2` rewrites the `:id` path segment) — re-fetch
  # rather than trusting `socket.assigns.group`, which is only ever set at
  # `mount/3` and would otherwise stay stuck on whichever group the
  # LiveView process first joined on. Only hits the DB again when the group
  # actually changed — switching weeks alone reuses `socket.assigns.group`.
  defp resolve_event_and_group(:group, params, socket, actor) do
    group =
      if params["id"] == socket.assigns.group.id do
        socket.assigns.group
      else
        Groups.get_group!(params["id"], actor: actor, load: [:parent, :group_type])
      end

    events = events_for(:group, group, nil, socket, actor)
    event = Enum.find(events, &(&1.id == params["event_id"])) || List.first(events)

    {event, group}
  end

  # The events offered in the header `<select>`. Group-first reuses
  # `socket.assigns.events` when still on the same group (cached at mount /
  # the last group switch) and only re-resolves them when the group actually
  # changed — see `resolve_event_and_group/4` above, which is also the only
  # other caller of this clause, so `event`/`_event` here is unused.
  # Event-first only knows the one event from the route, so resolve the
  # viewing group's other tracked events too (§4 shows the selector
  # regardless of how you got here).
  defp events_for(:group, group, _event, socket, actor) do
    if group.id == socket.assigns.group.id do
      socket.assigns.events
    else
      GroupTrackedEvents.resolve(group, actor) |> elem(0)
    end
  end

  defp events_for(:event, nil, event, _socket, _actor), do: [event]

  defp events_for(:event, group, event, _socket, actor) do
    own =
      Groups.list_events!(
        actor: actor,
        query: [filter: [group_id: group.id, tracks_attendance?: true]]
      )

    shared =
      SgAdmin.Groups.Queries.AncestorSharedEventByType.find_with_org_fallback(
        group.parent_id,
        group.group_type_id,
        group.organization_id
      )

    Enum.uniq_by([event | shared ++ own], & &1.id)
  end

  defp handle_params_with_group(nil, event, _event_id, _params, _actor, socket) do
    {:noreply,
     socket
     |> put_flash(:error, "Este evento todavía no tiene grupos adjuntos para tomar asistencia.")
     |> push_navigate(to: ~p"/events/#{event.id}/dashboard")}
  end

  # Group-first entry where the group contributes to no tracked event yet.
  defp handle_params_with_group(group, nil, _event_id, _params, _actor, socket) do
    {:noreply,
     assign(socket,
       group: group,
       event: nil,
       meeting: nil,
       week_date: Date.beginning_of_week(SgAdmin.LocalDate.today()),
       page_title: "Asistencia — #{group.name}",
       attendances: [],
       attendance_groups: [],
       attachable_groups: [],
       switchable_attendance_groups: [],
       other_led_groups: [],
       sidebar_group_counts: %{},
       group_progress: [],
       total_visitor_count: 0,
       current_mag: nil,
       member_history: %{},
       absence_reasons: [],
       leads_directly?: true,
       group_leader_name: nil
     )}
  end

  defp handle_params_with_group(group, event, event_id, params, actor, socket) do
    # Computed once per request and reused (via each query's `context:`) by
    # every Membership read below instead of each re-walking the group tree
    # from scratch — see the moduledoc note above `ActorManagesMembershipGroup.filter/3`.
    managed_group_ids =
      ActorManagesMembershipGroup.managed_group_ids(
        SgAdmin.Accounts.Checks.ActorProfile.id(actor)
      )

    socket =
      assign(socket,
        group: group,
        event: event,
        events: events_for(socket.assigns.entry, group, event, socket, actor),
        organizer?: event.group_id == group.id,
        leads_directly?: leads_directly?(group, actor),
        managed_group_ids: managed_group_ids,
        group_leader_name: group_leader_name(group, actor, managed_group_ids),
        absence_reasons: absence_reasons_for(group),
        page_title: "Asistencia — #{group.name}"
      )

    {week_date, meeting} =
      case params["week"] do
        nil ->
          week_date = Date.beginning_of_week(SgAdmin.LocalDate.today())
          meeting = current_week_meeting(event, group, event_id, actor)

          {week_date, meeting}

        date_string ->
          week_date = date_string |> Date.from_iso8601!() |> Date.beginning_of_week()

          meeting =
            SgAdmin.Groups.Actions.GetOrCreateCurrentMeeting.find(
              group.id,
              week_date,
              event_id,
              actor
            )

          {week_date, meeting}
      end

    socket =
      socket
      |> assign(week_date: week_date, meeting: meeting)
      |> then(fn socket ->
        if meeting do
          socket
          |> assign_attendances()
          |> assign_attendance_groups()
          |> assign_group_progress()
        else
          assign(socket,
            attendances: [],
            attendance_groups: [],
            attachable_groups: [],
            switchable_attendance_groups: [],
            other_led_groups: [],
            group_leader_names: %{},
            sidebar_group_counts: %{},
            group_progress: [],
            total_visitor_count: 0,
            current_mag: nil,
            member_history: %{}
          )
        end
      end)

    {:noreply, socket}
  end

  # A group-scoped event's current-week `Meeting` always exists on demand —
  # `group` is a group the actor already had to manage to be viewing it, so
  # get-or-create is safe. An organization-scoped event has no per-group
  # `Meeting` to get-or-create: minting one keyed on whatever group is being
  # viewed (as `get_or_create_current_meeting!` does) would wrongly become
  # that group's own private `Meeting` instead of the shared org-wide one,
  # so bootstrap it the same coordinator-gated way `default_viewing_group/2`
  # does for a first-ever visit — `Groups.generate_event_meeting/2`, which a
  # plain (non-coordinator) group leader isn't authorized to run, in which
  # case this returns `nil` (same "no meeting yet" state as a past week).
  defp current_week_meeting(%{group_id: group_id} = _event, group, event_id, actor)
       when not is_nil(group_id) do
    Groups.get_or_create_current_meeting!(group.id, %{event_id: event_id}, actor: actor)
  end

  defp current_week_meeting(event, group, event_id, actor) do
    case SgAdmin.Groups.Actions.GetOrCreateCurrentMeeting.find(
           group.id,
           Date.beginning_of_week(SgAdmin.LocalDate.today()),
           event_id,
           actor
         ) do
      nil ->
        case Groups.generate_event_meeting(event, actor: actor) do
          {:ok, _event} ->
            SgAdmin.Groups.Actions.GetOrCreateCurrentMeeting.find(
              group.id,
              Date.beginning_of_week(SgAdmin.LocalDate.today()),
              event_id,
              actor
            )

          {:error, _error} ->
            nil
        end

      meeting ->
        meeting
    end
  end

  def handle_event("pick_event", %{"event_id" => event_id}, socket) do
    cond do
      event_id == socket.assigns.event.id ->
        {:noreply, socket}

      socket.assigns.entry == :group ->
        {:noreply, push_patch(socket, to: attendance_path(socket.assigns, event_id: event_id))}

      # event-first: switching events drops into the canonical group-first URL
      :else ->
        {:noreply,
         push_navigate(socket,
           to: ~p"/groups/#{socket.assigns.group.id}/attendance?event_id=#{event_id}"
         )}
    end
  end

  # Marks only the still-unmarked rows, so a "Todos presentes" tap never
  # silently overwrites an absence the leader already recorded.
  def handle_event("mark_all_present", _params, socket) do
    actor = socket.assigns.current_user

    socket.assigns.attendances
    |> Enum.filter(&(&1.status == :unmarked))
    |> Enum.each(&Groups.set_attendance_status!(&1, %{status: :present}, actor: actor))

    {:noreply,
     socket
     |> assign_attendances()
     |> assign_group_progress()
     |> put_flash(:info, "Marcados los pendientes como presentes. Cambia los que falten.")}
  end

  # Marks this group's own participation in the current meeting as
  # deliberately skipped (holiday, special activity), so it doesn't read as
  # non-compliance in the network panel — see `EventAttendanceReport`'s
  # `group_skipped?/2`. Lives on the `MeetingAttendanceGroup` (the group's
  # attachment row), not on `Meeting` itself — an organization-scoped
  # `Meeting` is shared across every attached group, so skipping the
  # `Meeting` would wrongly affect groups other than the one being viewed.
  # The underlying `:unmarked` `Attendance` rows are left untouched; only
  # whether the roster is shown depends on `@current_mag.skipped?`. Uses the
  # non-bang update so a stale render still shows a flash instead of
  # crashing the LiveView.
  def handle_event("skip_meeting", _params, socket) do
    case socket.assigns.current_mag
         |> Ash.Changeset.for_update(:skip, %{}, actor: socket.assigns.current_user)
         |> Ash.update() do
      {:ok, mag} ->
        {:noreply,
         socket
         |> assign(current_mag: mag)
         |> put_flash(:info, "Marcado: no hubo reunión esta semana.")}

      {:error, _error} ->
        {:noreply, put_flash(socket, :error, "No se pudo marcar la reunión como saltada.")}
    end
  end

  def handle_event("restore_meeting", _params, socket) do
    mag =
      socket.assigns.current_mag
      |> Ash.Changeset.for_update(:restore, %{}, actor: socket.assigns.current_user)
      |> Ash.update!()

    {:noreply, assign(socket, current_mag: mag)}
  end

  # For a group-scoped event, offered to any leader viewing the "no meeting
  # yet" empty state below. For an organization-scoped event, only offered
  # to admins there (see `@current_profile.admin` in the template) — a
  # plain leader gets the "not_supported" flash below if somehow triggered
  # anyway (e.g. a stale render).
  def handle_event("create_meeting_for_week", _params, socket) do
    case create_week_meeting(
           socket.assigns.event,
           socket.assigns.group,
           socket.assigns.week_date,
           socket.assigns.current_user
         ) do
      {:ok, meeting} ->
        {:noreply,
         socket
         |> assign(meeting: meeting)
         |> assign_attendances()
         |> assign_attendance_groups()
         |> assign_group_progress()}

      {:error, :not_supported} ->
        {:noreply,
         put_flash(
           socket,
           :error,
           "No se pudo generar la reunión de este evento para esta fecha. Contacta a un administrador."
         )}
    end
  end

  # Two-button roster: Presente / Ausente. `:justified` is never set directly
  # from a button — it's reached by picking a reason on an absent row (see
  # `set_absence_reason` below). `status` arrives as a string from
  # phx-value-*; `Ash.Type.Atom` casts it on update.
  def handle_event("set_status", %{"id" => attendance_id, "status" => status}, socket) do
    # On mobile, marking someone absent opens the reason bottom sheet (§4);
    # it's `lg:hidden`, so this assign is inert on desktop.
    sheet = if status == "absent", do: attendance_id, else: nil

    {:noreply,
     socket
     |> assign(reason_sheet_for: sheet)
     |> update_attendance(
       attendance_id,
       %{status: status, absence_reason_id: nil, absence_reason_note: nil},
       &Groups.set_attendance_status!/3
     )}
  end

  def handle_event("open_reason_sheet", %{"id" => attendance_id}, socket) do
    {:noreply, assign(socket, reason_sheet_for: attendance_id)}
  end

  def handle_event("close_reason_sheet", _params, socket) do
    {:noreply, assign(socket, reason_sheet_for: nil)}
  end

  def handle_event("open_group_switcher", _params, socket) do
    {:noreply, assign(socket, group_switcher_open: true)}
  end

  def handle_event("close_group_switcher", _params, socket) do
    {:noreply, assign(socket, group_switcher_open: false)}
  end

  def handle_event("pick_reason", %{"id" => attendance_id} = params, socket) do
    attrs =
      case params["reason"] do
        blank when blank in [nil, ""] ->
          %{status: :absent, absence_reason_id: nil, absence_reason_note: nil}

        reason ->
          %{status: :justified, absence_reason_id: reason}
      end

    {:noreply,
     socket
     |> assign(reason_sheet_for: nil)
     |> update_attendance(attendance_id, attrs, &Groups.set_attendance_status!/3)}
  end

  # Picking a reason promotes an absent row to `:justified`; clearing it
  # (empty option) demotes it back to plain `:absent`. The `<select>` lives
  # in a tiny form alongside a hidden `attendance_id`, so `phx-change` sends
  # `%{"attendance_id" => id, "reason" => reason}`.
  def handle_event("set_absence_reason", %{"attendance_id" => attendance_id} = params, socket) do
    attrs =
      case params["reason"] do
        blank when blank in [nil, ""] ->
          %{status: :absent, absence_reason_id: nil, absence_reason_note: nil}

        reason ->
          %{status: :justified, absence_reason_id: reason}
      end

    {:noreply, update_attendance(socket, attendance_id, attrs, &Groups.set_attendance_status!/3)}
  end

  def handle_event("set_absence_reason_note", %{"id" => attendance_id} = params, socket) do
    {:noreply,
     update_attendance(socket, attendance_id, %{absence_reason_note: params["value"] || ""})}
  end

  def handle_event("update_visitor_count", %{"value" => value}, socket) do
    actor = socket.assigns.current_user
    mag = socket.assigns.current_mag

    if is_nil(mag) or not socket.assigns.event.allow_visitors? do
      {:noreply, socket}
    else
      case Integer.parse(value) do
        {count, _} when count >= 0 ->
          updated_mag =
            mag
            |> Ash.Changeset.for_update(:update, %{visitor_count: count}, actor: actor)
            |> Ash.update!()

          {:noreply, assign(socket, current_mag: updated_mag)}

        _ ->
          {:noreply, socket}
      end
    end
  end

  def handle_event("adjust_visitor_count", %{"delta" => delta}, socket) do
    actor = socket.assigns.current_user
    mag = socket.assigns.current_mag

    if is_nil(mag) or not socket.assigns.event.allow_visitors? do
      {:noreply, socket}
    else
      new_count = max(mag.visitor_count + String.to_integer(delta), 0)

      updated_mag =
        mag
        |> Ash.Changeset.for_update(:update, %{visitor_count: new_count}, actor: actor)
        |> Ash.update!()

      {:noreply, assign(socket, current_mag: updated_mag)}
    end
  end

  def handle_event("update_notes", %{"value" => notes}, socket) do
    actor = socket.assigns.current_user
    meeting = Groups.update_meeting!(socket.assigns.meeting, %{notes: notes}, actor: actor)

    {:noreply, assign(socket, meeting: meeting)}
  end

  def handle_event("select_attachable_group", %{"group_id" => group_id}, socket) do
    {:noreply, assign(socket, attachable_group_id: presence(group_id))}
  end

  def handle_event("attach_group", %{"group_id" => group_id}, socket) when group_id != "" do
    actor = socket.assigns.current_user

    Groups.create_meeting_attendance_group!(
      %{meeting_id: socket.assigns.meeting.id, group_id: group_id},
      actor: actor
    )

    {:noreply,
     socket
     |> put_flash(:info, "Grupo adjuntado")
     |> assign(attachable_group_id: nil)
     |> assign_attendances()
     |> assign_attendance_groups()
     |> assign_group_progress()}
  end

  def handle_event("attach_group", _params, socket), do: {:noreply, socket}

  def handle_event("detach_group", %{"id" => meeting_attendance_group_id}, socket) do
    actor = socket.assigns.current_user

    socket.assigns.attendance_groups
    |> Enum.find(&(&1.id == meeting_attendance_group_id))
    |> Groups.destroy_meeting_attendance_group!(actor: actor)

    {:noreply,
     socket
     |> put_flash(:info, "Grupo desadjuntado")
     |> assign_attendance_groups()
     |> assign_group_progress()}
  end

  # A group-scoped event's `Meeting` belongs to one group the actor must
  # already manage to be viewing this page — get-or-create it and attach its
  # descendant reporting-type groups, same as any other week.
  defp create_week_meeting(%{group_id: group_id} = event, group, week_date, actor)
       when not is_nil(group_id) do
    meeting =
      Groups.get_or_create_current_meeting!(
        group.id,
        %{week_date: week_date, event_id: event.id},
        actor: actor
      )

    :ok = SgAdmin.Groups.Changes.GenerateMeetingForEvent.attach_sources(meeting, event)

    {:ok, meeting}
  end

  # An organization-scoped event's `Meeting` has no group to scope creation
  # to: attaching every group of the reporting type across the whole
  # organization is the same privileged, `authorize?: false` fan-out
  # `Event.generate_meeting`'s policy guards (see
  # `ActorManagesGroupRecursively`'s moduledoc on org-scoped resources
  # always falling through to the admin bypass) — so this goes through that
  # authorized action itself (passing `:week_date` to target this
  # particular week instead of the current one) rather than replicating the
  # fan-out here with `authorize?: false`. A plain leaf-group leader gets
  # `{:error, :not_supported}` from the policy check; the template only
  # offers this button to admins in the first place (see
  # `@current_profile.admin`), so this is a defense-in-depth fallback, not
  # the primary gate.
  defp create_week_meeting(event, group, week_date, actor) do
    with {:ok, _event} <-
           Groups.generate_event_meeting(event, %{week_date: week_date}, actor: actor),
         meeting when not is_nil(meeting) <-
           SgAdmin.Groups.Actions.GetOrCreateCurrentMeeting.find(
             group.id,
             week_date,
             event.id,
             actor
           ) do
      {:ok, meeting}
    else
      _ -> {:error, :not_supported}
    end
  end

  # Builds a link back to this same screen, preserving the entry style
  # (group-first vs event-first). `opts` may override `:group_id`, `:event_id`
  # and `:week`.
  defp attendance_path(assigns, opts) do
    week = Keyword.get(opts, :week, assigns.week_date)
    group_id = Keyword.get(opts, :group_id, assigns.group.id)
    event_id = Keyword.get(opts, :event_id, assigns.event.id)
    week_string = Date.to_iso8601(week)

    case assigns.entry do
      :group ->
        ~p"/groups/#{group_id}/attendance?#{[event_id: event_id, week: week_string]}"

      :event ->
        params =
          if group_id == assigns.event.group_id,
            do: [week: week_string],
            else: [week: week_string, viewing_group_id: group_id]

        ~p"/events/#{event_id}/attendance?#{params}"
    end
  end

  defp leads_directly?(group, actor) do
    case SgAdmin.Accounts.Checks.ActorProfile.id(actor) do
      nil ->
        false

      profile_id ->
        Groups.list_groups_led_by!(
          actor: actor,
          query: [filter: [id: group.id, leaders: [id: profile_id]]]
        ) != []
    end
  end

  defp group_leader_name(group, actor, managed_group_ids) do
    Groups.list_group_memberships!(
      actor: actor,
      context: %{ActorManagesMembershipGroup.context_key() => managed_group_ids},
      query: [filter: [group_id: group.id, role: :leader, active: true]],
      load: [:profile]
    )
    |> case do
      [%{profile: %{name: name}} | _] -> name
      _ -> nil
    end
  end

  defp presence(""), do: nil
  defp presence(value), do: value

  # A group-scoped event's default viewing group is its own organizing
  # group. An organization-scoped event has no single "own" group — default
  # to the first attached attendance group the actor manages, alphabetically,
  # so the landing page is both deterministic and never exposes a group the
  # actor cannot take attendance for.
  defp default_viewing_group(%{group_id: group_id} = event, _actor) when not is_nil(group_id),
    do: event.group

  defp default_viewing_group(event, actor) do
    event
    |> EventScope.attendee_group_ids(actor)
    |> case do
      [] ->
        # No `Meeting` exists yet for this recurring event — normally
        # generated by the daily AshOban trigger, but that may not have run
        # yet (e.g. right after creating the event). Generate it on demand,
        # same as the manual "create meeting for this week" button does for
        # group-scoped events, so the first visit doesn't dead-end here.
        Groups.generate_event_meeting!(event, actor: actor)
        EventScope.attendee_group_ids(event, actor)

      group_ids ->
        group_ids
    end
    |> filter_actor_manageable(event.organization_id, actor)
    |> group_by_ids(actor)
  end

  defp group_by_ids([], _actor), do: nil

  defp group_by_ids(group_ids, actor) do
    Groups.list_groups!(
      actor: actor,
      query: [filter: [id: [in: group_ids]]],
      load: [:parent, :group_type]
    )
    |> Enum.min_by(& &1.name)
  end

  defp find_current_mag(meeting_id, group_id, actor) do
    SgAdmin.Groups.MeetingAttendanceGroup
    |> Ash.Query.filter(meeting_id == ^meeting_id and group_id == ^group_id)
    |> Ash.read_one(actor: actor, authorize?: false)
    |> case do
      {:ok, mag} -> mag
      _ -> nil
    end
  end

  # Active reasons for the group's organization, as `{id, name}` for the
  # roster `<select>` and the mobile bottom sheet (PLAN.md Etapa 8).
  defp absence_reasons_for(group) do
    Groups.list_absence_reasons!(
      authorize?: false,
      query: [filter: [organization_id: group.organization_id], sort: [name: :asc]]
    )
    |> Enum.map(&{&1.id, &1.name})
  end

  defp assign_attendances(socket) do
    actor = socket.assigns.current_user
    group = socket.assigns.group
    organizer? = socket.assigns.meeting.group_id == group.id
    current_mag = find_current_mag(socket.assigns.meeting.id, group.id, actor)

    attendances =
      Groups.list_meeting_attendances!(
        actor: actor,
        query: [filter: [meeting_id: socket.assigns.meeting.id]],
        load: [
          :profile,
          :reason,
          source_meeting_attendance_group: [:group],
          source_meeting_attendance_title: [:title]
        ]
      )
      |> then(fn attendances ->
        if organizer? do
          attendances
        else
          # Include attendances sourced from this group AND attendances for
          # profiles that are active members here but whose row was claimed by
          # another group (e.g. a leader who is also a member of a parent group
          # that was attached to the meeting first).
          member_profile_ids =
            Groups.list_group_memberships!(
              actor: actor,
              context: %{
                ActorManagesMembershipGroup.context_key() => socket.assigns.managed_group_ids
              },
              query: [filter: [group_id: group.id, active: true]]
            )
            |> MapSet.new(& &1.profile_id)

          Enum.filter(
            attendances,
            &(source_group_id(&1) == group.id or MapSet.member?(member_profile_ids, &1.profile_id))
          )
        end
      end)
      |> Enum.sort_by(&{source_label(&1), &1.profile.name})

    assign(socket,
      attendances: attendances,
      organizer?: organizer?,
      current_mag: current_mag,
      member_history:
        member_history(socket.assigns.event, actor, socket.assigns.managed_group_ids)
    )
  end

  # Per-member six-week strip + % shown in the roster's "Últimas 6" column.
  # Scoped to the meeting's **event** and covering every contributing group's
  # roster (`EventAttendanceReport`), so a supervisor marking a multi-group
  # meeting sees each person's history, not just their own group's members.
  defp member_history(nil, _actor, _managed_group_ids), do: %{}

  defp member_history(event, actor, managed_group_ids) do
    SgAdmin.Groups.EventAttendanceReport.by_member(event, actor,
      weeks: 6,
      managed_group_ids: managed_group_ids
    )
    |> Map.fetch!(:rows)
    |> Map.new(&{&1.membership.profile_id, &1})
  end

  # Bounds both the ancestor walk in `managed_attendance_groups/3` and the
  # descendant walk in `collect_trackable_descendants/5` against a corrupt or
  # unexpectedly deep `parent_id` chain.
  @max_hops 10

  defp assign_attendance_groups(socket) do
    actor = socket.assigns.current_user

    attendance_groups =
      Groups.list_meeting_attendance_groups!(
        actor: actor,
        query: [filter: [meeting_id: socket.assigns.meeting.id]],
        load: [:group]
      )
      |> Enum.sort_by(& &1.group.name)

    attached_group_ids = MapSet.new(attendance_groups, & &1.group_id)

    attachable_groups =
      Groups.list_groups!(
        actor: actor,
        query: [filter: [organization_id: socket.assigns.group.organization_id]]
      )
      |> Enum.reject(&MapSet.member?(attached_group_ids, &1.id))
      |> Enum.sort_by(& &1.name)

    switchable_attendance_groups =
      managed_attendance_groups(attendance_groups, socket.assigns.group.organization_id, actor)

    assign(socket,
      attendance_groups: attendance_groups,
      attachable_groups: attachable_groups,
      switchable_attendance_groups: switchable_attendance_groups,
      other_led_groups:
        other_led_groups(
          switchable_attendance_groups,
          socket.assigns.group.organization_id,
          actor
        ),
      group_leader_names:
        leader_names_by_group_id(
          Enum.map(attendance_groups, & &1.group_id),
          actor,
          socket.assigns.managed_group_ids
        ),
      sidebar_group_counts:
        sidebar_group_counts(socket.assigns.event, socket.assigns.week_date, actor)
    )
  end

  # Groups the actor leads directly that aren't already reachable from the
  # current event's switcher — e.g. a mentor's own "Mentoría" group while
  # viewing "Reunión de Grupos Pequeños". These belong to a different
  # `GroupType`/`Event` entirely (see `GroupTrackedEvents`), so they'd never
  # show up in `switchable_attendance_groups` no matter how long that list
  # grows. Surfaced separately in the switcher under "Otros grupos que
  # lideras" so a leader with groups of more than one type isn't stuck
  # needing to already know the other group's URL.
  #
  # A directly-led group with no attendance event of its own (a coordinator's
  # network — a Red, a Zona) is expanded into its descendant groups that DO
  # take attendance instead of being listed itself (which would be a dead
  # end — see `has_trackable_event?/2`), tagged with the network's name so
  # the switcher can group them under it.
  #
  # Returns `{group, network_name}` pairs; `network_name` is `nil` for a
  # directly-led group shown as itself.
  defp other_led_groups(switchable_attendance_groups, organization_id, actor) do
    profile_id = SgAdmin.Accounts.Checks.ActorProfile.id(actor)

    if is_nil(profile_id) do
      []
    else
      already_shown = MapSet.new(switchable_attendance_groups, & &1.group_id)

      led_groups =
        Groups.list_groups_led_by!(
          actor: actor,
          query: [filter: [leaders: [id: profile_id]]],
          load: [:group_type]
        )
        |> Enum.reject(&MapSet.member?(already_shown, &1.id))

      children_by_parent_id =
        Groups.list_groups!(
          actor: actor,
          authorize?: false,
          query: [filter: [organization_id: organization_id]],
          load: [:group_type]
        )
        |> Enum.group_by(& &1.parent_id)

      led_groups
      |> Enum.flat_map(&expand_led_group(&1, actor, children_by_parent_id))
      |> Enum.reject(fn {group, _network_name} -> MapSet.member?(already_shown, group.id) end)
      |> Enum.uniq_by(fn {group, _network_name} -> group.id end)
      |> Enum.sort_by(fn {group, network_name} -> {network_name || "", group.name} end)
    end
  end

  defp expand_led_group(group, actor, children_by_parent_id) do
    if has_trackable_event?(group, actor) do
      [{group, nil}]
    else
      children_by_parent_id
      |> Map.get(group.id, [])
      |> Enum.flat_map(
        &collect_trackable_descendants(&1, actor, children_by_parent_id, group.name, @max_hops)
      )
    end
  end

  defp collect_trackable_descendants(_group, _actor, _children_by_parent_id, _network_name, 0),
    do: []

  defp collect_trackable_descendants(group, actor, children_by_parent_id, network_name, hops_left) do
    if has_trackable_event?(group, actor) do
      [{group, network_name}]
    else
      children_by_parent_id
      |> Map.get(group.id, [])
      |> Enum.flat_map(
        &collect_trackable_descendants(
          &1,
          actor,
          children_by_parent_id,
          network_name,
          hops_left - 1
        )
      )
    end
  end

  # Whether a group has any attendance-taking `Event` to offer — its own, or
  # one shared by an ancestor/org-wide event reporting to its `GroupType`
  # (same lookup `GroupTrackedEvents.resolve/2` does), without that
  # function's side effect of generating and attaching the current week's
  # `Meeting`. Filters umbrella groups a leader manages higher up the
  # hierarchy (a Red, a Zona) out of "Otros grupos que lideras" — those
  # never take attendance themselves, so listing them would just be a dead
  # end.
  defp has_trackable_event?(group, actor) do
    Groups.list_events!(
      actor: actor,
      query: [filter: [group_id: group.id, tracks_attendance?: true]]
    ) != [] or
      SgAdmin.Groups.Queries.AncestorSharedEventByType.find_with_org_fallback(
        group.parent_id,
        group.group_type_id,
        group.organization_id
      ) != []
  end

  # One group's leader name each, for every attached group at once — shared
  # by the sidebar (`sidebar_groups/5`, one row per switchable group) and
  # `assign_group_progress/1` (the organizer's per-group breakdown), rather
  # than each separately loading `Group.leaders` (a `Membership` read whose
  # authorization the `context:` optimization above can't reach, since it's
  # a nested relationship load rather than a direct `Groups.list_group_memberships!`
  # call — see the moduledoc note above `ActorManagesMembershipGroup.filter/3`).
  defp leader_names_by_group_id([], _actor, _managed_group_ids), do: %{}

  defp leader_names_by_group_id(group_ids, actor, managed_group_ids) do
    Groups.list_group_memberships!(
      actor: actor,
      context: %{ActorManagesMembershipGroup.context_key() => managed_group_ids},
      query: [
        filter: [group_id: [in: group_ids], role: [in: [:leader, :sub_leader, :coordinator]]]
      ],
      load: [:profile]
    )
    |> Map.new(&{&1.group_id, &1.profile.name})
  end

  # Per-group `{total, unmarked}` counts for every group contributing to this
  # event this week, taken straight from the stored `Meeting`s rather than
  # from `@attendances` (which `assign_attendances/1` deliberately narrows to
  # the group currently being viewed). Without this, a sibling group's
  # sidebar tag would only ever reflect whatever slice of its roster happened
  # to ride along in the current group's meeting.
  defp sidebar_group_counts(nil, _week_date, _actor), do: %{}

  defp sidebar_group_counts(event, week_date, actor) do
    Groups.list_group_meetings!(
      actor: actor,
      query: [filter: [event_id: event.id, week_date: week_date]],
      load: [attendances: [:source_meeting_attendance_group]]
    )
    |> Enum.flat_map(& &1.attendances)
    |> Enum.group_by(&source_group_id/1)
    |> Map.new(fn {gid, atts} ->
      {gid, {length(atts), Enum.count(atts, &(&1.status == :unmarked))}}
    end)
  end

  # An organization-scoped event can have every one of its ~200+ small
  # groups attached to the same meeting. Rather than asking `Ash.can?` once
  # per attached group (an ancestor walk each time), resolve the actor's own
  # led groups in a single query, then walk each attached group's `parent_id`
  # chain against an in-memory id -> parent_id map built from one org-wide
  # projection — no per-group queries either way.
  defp managed_attendance_groups(attendance_groups, organization_id, actor) do
    profile_id = SgAdmin.Accounts.Checks.ActorProfile.id(actor)

    cond do
      SgAdmin.Accounts.Checks.ActorIsAdmin.match?(actor, nil, []) ->
        attendance_groups

      is_nil(profile_id) ->
        []

      true ->
        led_group_ids =
          Groups.list_groups_led_by!(
            actor: actor,
            query: [filter: [leaders: [id: profile_id]]]
          )
          |> MapSet.new(& &1.id)

        parent_by_id =
          Groups.list_groups!(
            actor: actor,
            authorize?: false,
            query: [filter: [organization_id: organization_id]]
          )
          |> Map.new(&{&1.id, &1.parent_id})

        Enum.filter(
          attendance_groups,
          &manages?(&1.group_id, led_group_ids, parent_by_id, @max_hops)
        )
    end
  end

  defp manages?(nil, _led_group_ids, _parent_by_id, _hops_left), do: false
  defp manages?(_group_id, _led_group_ids, _parent_by_id, 0), do: false

  defp manages?(group_id, led_group_ids, parent_by_id, hops_left) do
    MapSet.member?(led_group_ids, group_id) or
      manages?(Map.get(parent_by_id, group_id), led_group_ids, parent_by_id, hops_left - 1)
  end

  # Filters a list of group IDs to only those the actor directly leads or
  # leads via an ancestor — same ancestor-walk as `managed_attendance_groups`.
  # Admins pass through all IDs unchanged.
  defp filter_actor_manageable(group_ids, organization_id, actor) do
    cond do
      SgAdmin.Accounts.Checks.ActorIsAdmin.match?(actor, nil, []) ->
        group_ids

      is_nil(SgAdmin.Accounts.Checks.ActorProfile.id(actor)) ->
        []

      true ->
        profile_id = SgAdmin.Accounts.Checks.ActorProfile.id(actor)

        led_group_ids =
          Groups.list_groups_led_by!(
            actor: actor,
            query: [filter: [leaders: [id: profile_id]]]
          )
          |> MapSet.new(& &1.id)

        parent_by_id =
          Groups.list_groups!(
            actor: actor,
            authorize?: false,
            query: [filter: [organization_id: organization_id]]
          )
          |> Map.new(&{&1.id, &1.parent_id})

        Enum.filter(group_ids, &manages?(&1, led_group_ids, parent_by_id, @max_hops))
    end
  end

  # Per-group reporting progress for the organizer's dashboard: one row per
  # attached group (excluding the organizer's own group, which has no
  # separate leader to report), with its attendance counts and leader name.
  #
  # Only surfaced when the organizing group has no roster of its own (e.g.
  # "Red Norte" exists purely to fan attendance out to its small groups) —
  # otherwise the organizer *is* a reporting party too (e.g. "Culto" with a
  # "Mentoria" group attached alongside its own members), and the flat
  # person list below remains the better view for that handful of names.
  defp assign_group_progress(socket) do
    own_roster? =
      Enum.any?(socket.assigns.attendances, &(source_group_id(&1) == socket.assigns.group.id))

    reporting_groups =
      Enum.reject(socket.assigns.attendance_groups, &(&1.group_id == socket.assigns.group.id))

    if socket.assigns.organizer? && !own_roster? && length(reporting_groups) > 1 do
      attendances_by_group = Enum.group_by(socket.assigns.attendances, &source_group_id/1)

      group_progress =
        reporting_groups
        |> Enum.map(fn attendance_group ->
          group_attendances = Map.get(attendances_by_group, attendance_group.group_id, [])

          %{
            id: attendance_group.group_id,
            name: attendance_group.group.name,
            leader_name: Map.get(socket.assigns.group_leader_names, attendance_group.group_id),
            total: length(group_attendances),
            present: count_by_status(group_attendances, :present),
            absent: count_by_status(group_attendances, :absent),
            justified: count_by_status(group_attendances, :justified),
            unmarked: count_by_status(group_attendances, :unmarked)
          }
        end)
        |> Enum.sort_by(& &1.name)

      total_visitor_count =
        Enum.sum_by(socket.assigns.attendance_groups, & &1.visitor_count)

      assign(socket, group_progress: group_progress, total_visitor_count: total_visitor_count)
    else
      assign(socket, group_progress: [], total_visitor_count: 0)
    end
  end

  defp update_attendance(socket, attendance_id, attrs, action \\ &Groups.update_attendance!/3) do
    actor = socket.assigns.current_user
    attendance = Enum.find(socket.assigns.attendances, &(&1.id == attendance_id))
    updated = action.(attendance, attrs, actor: actor)

    attendances =
      Enum.map(socket.assigns.attendances, fn
        %{id: ^attendance_id} ->
          %{
            updated
            | profile: attendance.profile,
              source_meeting_attendance_group: attendance.source_meeting_attendance_group,
              source_meeting_attendance_title: attendance.source_meeting_attendance_title
          }

        other ->
          other
      end)

    assign(socket, attendances: attendances)
  end

  defp source_group_id(%{source_meeting_attendance_group: %{group_id: group_id}}), do: group_id
  defp source_group_id(_attendance), do: nil

  defp source_label(%{source_meeting_attendance_group: %{group: group}}) when not is_nil(group),
    do: group.name

  defp source_label(%{source_meeting_attendance_title: %{title: title}}) when not is_nil(title),
    do: title.name

  defp source_label(_attendance), do: ""

  defp count_by_status(attendances, status), do: Enum.count(attendances, &(&1.status == status))

  defp marked_pct([]), do: 0

  defp marked_pct(attendances) do
    marked = Enum.count(attendances, &(&1.status != :unmarked))
    round(marked / length(attendances) * 100)
  end

  defp event_date(week_date, %{weekday: weekday}) when is_integer(weekday) do
    Date.add(week_date, weekday - 1)
  end

  defp event_date(week_date, _event), do: week_date

  # Human-readable "when" line for the event's occurrence this week.
  defp event_when(week_date, event) do
    date = Calendar.strftime(event_date(week_date, event), "%d %b %Y")

    case event do
      %{time: %Time{} = time} -> "#{date} · #{Calendar.strftime(time, "%H:%M")}"
      _ -> date
    end
  end

  defp group_type_name(%{group_type: %{name: name}}), do: name
  defp group_type_name(_group), do: nil

  # Always six cells, oldest → newest, padded with "no data" at the front so
  # the strip reads consistently even for a member with < 6 weeks of history.
  defp history_strip(%{statuses: statuses}) do
    last6 = Enum.take(statuses, -6)
    List.duplicate(:unmarked, max(0, 6 - length(last6))) ++ last6
  end

  defp history_strip(_), do: List.duplicate(:unmarked, 6)

  # Border style/width carries the status too, not just background color
  # (handoff_ux_sugerencias.md #7) — present is the unmarked-exception
  # baseline (solid fill, no border); absent/justified/sin marcar each get a
  # distinct stroke so they're still told apart without relying on hue.
  defp history_dot_class(:present), do: "bg-secondary"

  defp history_dot_class(:justified),
    do: "bg-[#ffe0d9] border border-dashed border-base-content/40"

  defp history_dot_class(:absent), do: "bg-primary border-2 border-base-content/60"

  defp history_dot_class(_unmarked),
    do: "bg-[#eae7e7] border border-dotted border-base-content/30"

  defp history_percent(%{percent: nil}), do: "—"
  defp history_percent(%{percent: percent}), do: "#{round(percent)}%"

  defp grouped_attendances(attendances) do
    Enum.chunk_by(attendances, &source_label/1)
  end

  defp group_label(group) do
    if group.parent, do: "#{group.name} · #{group.parent.name}", else: group.name
  end

  # --- §4 roster table -------------------------------------------------

  @roster_btn "min-h-8 rounded-[7px] px-2.5 py-1 text-xs font-semibold whitespace-nowrap"

  defp roster_btn_class(:present, :present),
    do: @roster_btn <> " border border-[#444141] bg-[#444141] text-[#f8f4f4]"

  defp roster_btn_class(_status, :present),
    do: @roster_btn <> " border border-base-300 bg-base-100 text-base-content/70"

  defp roster_btn_class(:absent, :absent),
    do: @roster_btn <> " border border-primary bg-primary text-primary-content"

  defp roster_btn_class(:justified, :absent),
    do: @roster_btn <> " border border-[#ffc4b8] bg-[#fff2ef] text-[#7c1405]"

  defp roster_btn_class(_status, :absent),
    do: @roster_btn <> " border border-base-300 bg-base-100 text-base-content/70"

  defp count_marked(attendances),
    do: Enum.count(attendances, &(&1.status in [:present, :absent, :justified]))

  defp reason_name(%{reason: %{name: name}}), do: name
  defp reason_name(_), do: "Otro"

  defp history_percent_or_dash(nil), do: "—"
  defp history_percent_or_dash(history), do: history_percent(history)

  defp member_meta(attendance, member_history) do
    case member_history[attendance.profile.id] do
      %{membership: %{role: role}} when role in [:leader, :sub_leader, :coordinator] ->
        "Líder del grupo"

      %{membership: %{inserted_at: %{} = at}} ->
        "Miembro desde #{at.year}"

      _ ->
        nil
    end
  end

  defp save_hint(attendances) do
    if count_by_status(attendances, :unmarked) == 0 do
      "Editable hasta la semana siguiente. Queda registrado quién marcó y cuándo."
    else
      "Se guarda al instante; los que faltan quedan sin marcar y siguen apareciendo como pendientes."
    end
  end

  # The network groups list of §4: each switchable group with a
  # Listo / Incompleto / Sin marcar tag, plus the `patch` path to switch to
  # it (see `SgAdminWeb.Components.GroupSwitcher`). Sibling groups use
  # `base_counts` — the per-group snapshot from `sidebar_group_counts/3`,
  # correct regardless of which group is selected — while the
  # currently-viewed group uses its live `@attendances` so its own tag
  # reflects unsaved marks immediately.
  defp sidebar_groups(
         switchable,
         attendances,
         current_group_id,
         base_counts,
         leader_names,
         outer_assigns
       ) do
    live_counts =
      attendances
      |> Enum.group_by(&source_group_id/1)
      |> Map.new(fn {gid, atts} ->
        {gid, {length(atts), Enum.count(atts, &(&1.status == :unmarked))}}
      end)

    Enum.map(switchable, fn ag ->
      counts =
        if ag.group_id == current_group_id,
          do: Map.get(live_counts, ag.group_id, {0, 0}),
          else: Map.get(base_counts, ag.group_id, {0, 0})

      %{
        group_id: ag.group_id,
        name: ag.group.name,
        leader_name: Map.get(leader_names, ag.group_id),
        status: sidebar_status(counts),
        path: attendance_path(outer_assigns, group_id: ag.group_id),
        section: :network
      }
    end)
  end

  defp sidebar_status({total, unmarked}) when total == 0 or total == unmarked, do: :untouched
  defp sidebar_status({_total, 0}), do: :done
  defp sidebar_status(_), do: :partial

  # Rows for groups the actor leads that belong to a different
  # `GroupType`/`Event` than the one currently being viewed (see
  # `other_led_groups/2`) — no attendance status to show (they don't
  # contribute to this meeting), just a way to jump over. No `event_id`/`week`
  # in the path: the target group picks its own default event on arrival
  # (`resolve_event_and_group(:group, ...)`).
  # Always `:navigate` (full remount), regardless of the switcher's own
  # `kind` — these rows jump to a different event/entry context than
  # whatever's currently mounted (see `GroupSwitcher.row_kind/2`), and a
  # `patch` there leaves `entry` stuck on the old value, silently
  # misreading the new URL's params instead of switching.
  defp other_group_rows(other_led_groups) do
    Enum.map(other_led_groups, fn {group, network_name} ->
      %{
        group_id: group.id,
        name: group.name,
        leader_name: nil,
        status: nil,
        path: ~p"/groups/#{group.id}/attendance",
        section: :other_types,
        kind: :navigate,
        network_name: network_name,
        type_name: group.group_type && group.group_type.name,
        type_color: GroupSwitcher.type_badge_color(group.group_type_id)
      }
    end)
  end

  # Group-first entry, group contributes to no tracked event yet.
  def render(%{entry: :group, event: nil} = assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title={@group.name}
      back={~p"/"}
    >
      <div class="card bg-base-100 shadow-sm max-w-lg mx-auto">
        <div class="card-body gap-4">
          <h1 class="text-xl font-bold">{@group.name}</h1>
          <div class="flex gap-3">
            <.link navigate={~p"/groups/#{@group.id}/dashboard"} class="link text-sm opacity-70">
              Ver panel del grupo
            </.link>
            <.link navigate={~p"/groups/#{@group.id}/members"} class="link text-sm opacity-70">
              Miembros
            </.link>
          </div>
          <p class="opacity-70 text-sm py-6 text-center">
            Este grupo todavía no tiene ningún evento con seguimiento de asistencia.
          </p>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end

  def render(assigns) do
    assigns =
      assigns
      |> assign(
        :sidebar_groups,
        sidebar_groups(
          assigns.switchable_attendance_groups,
          assigns.attendances,
          assigns.group.id,
          assigns.sidebar_group_counts,
          assigns.group_leader_names,
          assigns
        ) ++ other_group_rows(assigns.other_led_groups)
      )
      |> assign(
        :reason_sheet_attendance,
        assigns.reason_sheet_for &&
          Enum.find(assigns.attendances, &(&1.id == assigns.reason_sheet_for))
      )

    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      can_take_attendance?={@can_take_attendance?}
      page_title={@event.title || @group.name}
      crumb={group_label(@group)}
      active={:attendance}
      back={~p"/"}
    >
      <div class="-m-4 flex min-h-[calc(100vh-3.5rem)] lg:-m-[22px]">
        <GroupSwitcher.aside
          rows={@sidebar_groups}
          current_group_id={@group.id}
          kind={:patch}
          empty_text="Solo estás marcando este grupo. Los demás grupos de la red aparecen aquí cuando puedes capturarlos."
        />

        <div class="flex min-w-0 flex-1 flex-col">
          <div
            :if={not @leads_directly? && @group_leader_name}
            class="border-b border-[#ffe0d9] bg-[#fff2ef] px-4 py-2.5 text-[13px] text-[#7c1405] lg:px-[22px]"
          >
            Estás marcando en nombre de <strong>{@group_leader_name}</strong>. El registro queda con tu nombre.
          </div>

          <div class="flex flex-wrap items-center gap-2.5 border-b border-base-200 bg-base-200 px-4 py-2.5 lg:px-[22px]">
            <span class="text-[11px] font-semibold text-base-content/70">Evento</span>
            <GroupSwitcher.mobile_trigger rows={@sidebar_groups} current_group_name={@group.name} />
            <form :if={@events != []} id="pick_event_form" phx-change="pick_event">
              <select
                aria-label="Evento"
                name="event_id"
                class="h-8 rounded-[7px] border border-[#bab6b6] bg-base-100 px-2 text-[13px] font-semibold disabled:opacity-100"
                disabled={length(@events) <= 1}
              >
                <option :for={e <- @events} value={e.id} selected={e.id == @event.id}>
                  {e.title || @group.name}
                </option>
              </select>
            </form>
            <span :if={@events == []} class="text-[13px] font-semibold">
              {@event.title || @group.name}
            </span>
            <span class="text-xs text-base-content/70">{event_when(@week_date, @event)}</span>
            <span
              :if={group_type_name(@group)}
              class="rounded-full bg-base-300 px-2 py-0.5 text-[10px] font-semibold text-base-content/70"
            >
              {group_type_name(@group)}
            </span>
            <span
              :if={@event.defines_presence?}
              class="rounded-full bg-[#fff2ef] px-2 py-0.5 text-[10px] font-semibold text-[#7c1405]"
            >
              define presencia
            </span>
          </div>

          <div class="flex flex-wrap items-center justify-between gap-x-5 gap-y-2.5 border-b border-base-300 px-4 py-3 lg:px-[22px]">
            <div class="flex min-w-0 flex-1 basis-56 flex-col gap-2">
              <div class="min-w-0">
                <p class="text-[17px] font-bold">{group_label(@group)}</p>
                <p class="mt-px text-xs text-base-content/70">
                  <span :if={@meeting && @current_mag && not @current_mag.skipped?}>
                    {count_marked(@attendances)} de {length(@attendances)} marcados ·
                  </span>
                  {event_when(@week_date, @event)}
                </p>
              </div>
              <div class="flex items-center gap-3">
                <button
                  :if={
                    @meeting && @current_mag && not @current_mag.skipped? &&
                      count_by_status(@attendances, :unmarked) > 0
                  }
                  type="button"
                  phx-click="mark_all_present"
                  class="btn btn-sm self-start rounded-[7px]"
                >
                  Todos presentes
                </button>
                <button
                  :if={@meeting && @current_mag && not @current_mag.skipped?}
                  type="button"
                  phx-click="skip_meeting"
                  class="btn btn-sm btn-ghost self-start rounded-[7px]"
                >
                  No hubo reunión
                </button>
                <.link
                  navigate={~p"/groups/#{@group.id}/dashboard"}
                  class="link text-xs text-base-content/70"
                >
                  Ver panel
                </.link>
                <.link
                  navigate={~p"/groups/#{@group.id}/members"}
                  class="link text-xs text-base-content/70"
                >
                  Miembros
                </.link>
              </div>
            </div>
            <div class="flex flex-none flex-wrap items-center gap-2">
              <.link
                patch={attendance_path(assigns, week: Date.add(@week_date, -7))}
                class="btn btn-ghost btn-xs"
              >
                ‹
              </.link>
              <span class="text-xs font-semibold tabular-nums">
                {Calendar.strftime(event_date(@week_date, @event), "%d %b %Y")}
              </span>
              <.link
                patch={attendance_path(assigns, week: Date.add(@week_date, 7))}
                class="btn btn-ghost btn-xs"
              >
                ›
              </.link>
              <button
                :if={@meeting && @organizer?}
                type="button"
                onclick="attached_groups_modal.showModal()"
                class="btn btn-ghost btn-sm"
              >
                Grupos adjuntos
              </button>
            </div>
          </div>

          <div
            :if={@meeting && @current_mag && not @current_mag.skipped?}
            class="h-[3px] w-full bg-base-200"
          >
            <div class="h-full bg-primary transition-all" style={"width:#{marked_pct(@attendances)}%"}>
            </div>
          </div>

          <div :if={@meeting && @current_mag && @current_mag.skipped?} class="p-10 text-center">
            <p class="text-sm font-semibold">No hubo reunión esta semana</p>
            <p class="mt-1 text-xs text-base-content/70">
              No se cuenta como pendiente para nadie del grupo.
            </p>
            <button
              type="button"
              phx-click="restore_meeting"
              class="btn btn-sm btn-ghost mt-3 rounded-[7px]"
            >
              Deshacer
            </button>
          </div>

          <div :if={is_nil(@meeting) && @event.group_id} class="p-10 text-center">
            <p class="mb-4 text-sm text-base-content/70">
              No hay una reunión para esta semana todavía.
            </p>
            <button type="button" phx-click="create_meeting_for_week" class="btn btn-primary btn-sm">
              Crear reunión para esta fecha
            </button>
          </div>

          <div
            :if={is_nil(@meeting) && is_nil(@event.group_id) && !@current_profile.admin}
            class="p-10 text-center text-sm text-base-content/70"
          >
            Esta reunión combina varios grupos de la organización y se genera automáticamente cada
            semana. Si falta la de esta fecha, contacta a un administrador.
          </div>

          <div
            :if={is_nil(@meeting) && is_nil(@event.group_id) && @current_profile.admin}
            class="p-10 text-center"
          >
            <p class="mb-4 text-sm text-base-content/70">
              Esta reunión combina varios grupos y no se generó para esta fecha (por ejemplo, si el
              servidor no estaba activo esa semana).
            </p>
            <button type="button" phx-click="create_meeting_for_week" class="btn btn-primary btn-sm">
              Generar reunión para esta fecha
            </button>
          </div>

          <%!-- Mobile roster: one card per member, two taps max (§4). Marks
               persist on tap; "Ausente" opens the reason bottom sheet. --%>
          <div
            :if={@meeting && @current_mag && not @current_mag.skipped?}
            id="roster-mobile"
            class="flex flex-col lg:hidden"
          >
            <%= for group_attendances <- grouped_attendances(@attendances) do %>
              <div
                :if={length(grouped_attendances(@attendances)) > 1}
                class="border-b border-base-200 bg-base-200/60 px-4 py-1.5 text-[11px] font-semibold uppercase tracking-wide text-base-content/70"
              >
                {source_label(hd(group_attendances))}
              </div>
              <div
                :for={attendance <- group_attendances}
                class="flex flex-col gap-2 border-b border-base-200 px-4 py-3"
              >
                <div class="flex items-start justify-between gap-2.5">
                  <div class="min-w-0 flex-1 pt-0.5">
                    <span class="block text-[15px] font-semibold leading-tight">
                      {attendance.profile.name}
                    </span>
                    <div
                      :if={member_meta(attendance, @member_history)}
                      class="mt-0.5 text-xs leading-snug text-base-content/70"
                    >
                      {member_meta(attendance, @member_history)}
                    </div>
                  </div>
                  <div class="flex flex-none gap-1">
                    <button
                      type="button"
                      phx-click="set_status"
                      phx-value-id={attendance.id}
                      phx-value-status="present"
                      class={[
                        roster_btn_class(attendance.status, :present),
                        "min-h-11 min-w-[80px] text-center"
                      ]}
                    >
                      Presente
                    </button>
                    <button
                      type="button"
                      phx-click="set_status"
                      phx-value-id={attendance.id}
                      phx-value-status="absent"
                      class={[
                        roster_btn_class(attendance.status, :absent),
                        "min-h-11 min-w-[80px] text-center"
                      ]}
                    >
                      Ausente
                    </button>
                  </div>
                </div>
                <button
                  :if={attendance.status in [:absent, :justified]}
                  type="button"
                  phx-click="open_reason_sheet"
                  phx-value-id={attendance.id}
                  class="flex items-center gap-2 self-start text-xs text-[#7c1405]"
                >
                  <span :if={attendance.status == :justified} class="font-bold">
                    Justificada · {reason_name(attendance)}
                  </span>
                  <span :if={attendance.status == :absent} class="font-bold">Sin motivo — ausente</span>
                  <span class="text-primary underline underline-offset-2">cambiar</span>
                </button>
              </div>
            <% end %>
            <p :if={@attendances == []} class="p-8 text-center text-sm text-base-content/70">
              Esta reunión todavía no tiene miembros en la lista.
            </p>
          </div>

          <div
            :if={@meeting && @current_mag && not @current_mag.skipped?}
            id="roster"
            class="hidden overflow-x-auto lg:block"
          >
            <table class="w-full min-w-[680px] text-[13px]">
              <thead>
                <tr class="text-[11px] font-semibold text-base-content/70 [&>th]:border-b [&>th]:border-base-200 [&>th]:px-2.5 [&>th]:py-2.5 [&>th:first-child]:pl-4 lg:[&>th:first-child]:pl-[22px]">
                  <th class="text-left">Miembro</th>
                  <th class="text-left">Últimas 6</th>
                  <th class="text-right">%</th>
                  <th class="text-left">Asistencia</th>
                  <th class="text-left">Motivo</th>
                </tr>
              </thead>
              <tbody>
                <%= for group_attendances <- grouped_attendances(@attendances) do %>
                  <tr :if={length(grouped_attendances(@attendances)) > 1}>
                    <td
                      colspan="5"
                      class="border-b border-base-200 bg-base-200/60 px-4 py-1.5 text-[11px] font-semibold uppercase tracking-wide text-base-content/70 lg:px-[22px]"
                    >
                      {source_label(hd(group_attendances))}
                    </td>
                  </tr>
                  <tr
                    :for={attendance <- group_attendances}
                    class="[&>td]:border-b [&>td]:border-base-200 [&>td]:px-2.5 [&>td]:py-2.5 [&>td:first-child]:pl-4 lg:[&>td:first-child]:pl-[22px]"
                  >
                    <td>
                      <span class="font-semibold">{attendance.profile.name}</span>
                      <div
                        :if={member_meta(attendance, @member_history)}
                        class="text-xs text-base-content/70"
                      >
                        {member_meta(attendance, @member_history)}
                      </div>
                    </td>
                    <td>
                      <div class="flex gap-[3px]">
                        <span
                          :for={status <- history_strip(@member_history[attendance.profile.id])}
                          class={["h-4 w-[9px] rounded-[2px]", history_dot_class(status)]}
                        />
                      </div>
                    </td>
                    <td class="text-right font-semibold tabular-nums">
                      {history_percent_or_dash(@member_history[attendance.profile.id])}
                    </td>
                    <td>
                      <div class="flex gap-1.5">
                        <button
                          type="button"
                          phx-click="set_status"
                          phx-value-id={attendance.id}
                          phx-value-status="present"
                          class={roster_btn_class(attendance.status, :present)}
                        >
                          Presente
                        </button>
                        <button
                          type="button"
                          phx-click="set_status"
                          phx-value-id={attendance.id}
                          phx-value-status="absent"
                          class={roster_btn_class(attendance.status, :absent)}
                        >
                          Ausente
                        </button>
                      </div>
                    </td>
                    <td>
                      <form
                        :if={attendance.status in [:absent, :justified]}
                        id={"reason_form_#{attendance.id}"}
                        phx-change="set_absence_reason"
                        class="flex flex-col gap-1"
                      >
                        <input type="hidden" name="attendance_id" value={attendance.id} />
                        <select
                          aria-label="Motivo de ausencia"
                          name="reason"
                          class="h-8 max-w-[186px] rounded-[7px] border border-[#bab6b6] bg-base-100 px-2 text-[13px]"
                        >
                          <option value="" selected={is_nil(attendance.absence_reason_id)}>
                            Sin motivo — ausente
                          </option>
                          <option
                            :for={{value, label} <- @absence_reasons}
                            value={value}
                            selected={attendance.absence_reason_id == value}
                          >
                            {label}
                          </option>
                        </select>
                        <input
                          type="text"
                          phx-blur="set_absence_reason_note"
                          phx-value-id={attendance.id}
                          name="value"
                          value={attendance.absence_reason_note}
                          placeholder="Detalle (opcional)"
                          class="h-8 max-w-[186px] rounded-[7px] border border-base-300 bg-base-100 px-2 text-[13px]"
                        />
                      </form>
                      <span
                        :if={attendance.status not in [:absent, :justified]}
                        class="text-xs text-base-content/70"
                      >
                        —
                      </span>
                    </td>
                  </tr>
                <% end %>
              </tbody>
            </table>
            <p :if={@attendances == []} class="p-8 text-center text-sm text-base-content/70">
              Esta reunión todavía no tiene miembros en la lista.
            </p>
          </div>

          <div
            :if={@meeting}
            class="mt-auto flex flex-wrap items-center justify-between gap-x-5 gap-y-3 border-t border-base-300 bg-base-200 px-4 py-3.5 lg:px-[22px]"
          >
            <div :if={@current_mag && @event.allow_visitors?} class="flex items-center gap-3.5">
              <div>
                <div class="text-[13px] font-semibold">Visitas</div>
                <div class="text-xs text-base-content/70">No están en la lista</div>
              </div>
              <div class="flex items-center overflow-hidden rounded-[7px] border border-[#bab6b6] bg-base-100">
                <button
                  type="button"
                  phx-click="adjust_visitor_count"
                  phx-value-delta="-1"
                  class="h-8 w-8 border-r border-base-300 text-base"
                >
                  −
                </button>
                <span class="w-10 text-center text-[15px] font-semibold tabular-nums">
                  {@current_mag.visitor_count}
                </span>
                <button
                  type="button"
                  phx-click="adjust_visitor_count"
                  phx-value-delta="1"
                  class="h-8 w-8 border-l border-base-300 text-base"
                >
                  +
                </button>
              </div>
              <input
                type="number"
                id="visitor_count"
                name="value"
                min="0"
                value={@current_mag.visitor_count}
                phx-blur="update_visitor_count"
                class="hidden"
              />
            </div>

            <input
              type="text"
              id="notes"
              name="value"
              value={@meeting.notes}
              phx-blur="update_notes"
              placeholder="Notas de la reunión (opcional)"
              class="h-8 min-w-0 flex-1 basis-64 rounded-[7px] border border-base-300 bg-base-100 px-2 text-[13px]"
            />

            <p class="basis-full text-xs leading-normal text-base-content/70 md:max-w-md md:basis-auto md:text-right">
              {save_hint(@attendances)}
            </p>
          </div>
        </div>
      </div>

      <.modal
        :if={@meeting && @organizer?}
        id="attached_groups_modal"
        title="Grupos que aportan asistencia"
      >
        <ul class="divide-y divide-base-200">
          <li
            :for={attendance_group <- @attendance_groups}
            class="py-2 flex items-center justify-between"
          >
            <span>
              {attendance_group.group.name}
              <span :if={attendance_group.group_id == @group.id} class="opacity-70 text-xs">
                (este grupo)
              </span>
            </span>
            <button
              :if={attendance_group.group_id != @group.id}
              type="button"
              phx-click="detach_group"
              phx-value-id={attendance_group.id}
              data-confirm={"¿Quitar a #{attendance_group.group.name} de esta reunión?"}
              class="btn btn-ghost btn-xs text-error"
            >
              Quitar
            </button>
          </li>
        </ul>

        <form
          :if={@attachable_groups != []}
          phx-submit="attach_group"
          class="flex gap-2 items-center mt-3"
        >
          <select
            aria-label="Grupo"
            name="group_id"
            phx-change="select_attachable_group"
            class="select select-sm flex-1"
          >
            <option value="">Selecciona un grupo…</option>
            <option :for={candidate <- @attachable_groups} value={candidate.id}>
              {candidate.name}
            </option>
          </select>
          <button type="submit" class="btn btn-primary btn-sm" disabled={is_nil(@attachable_group_id)}>
            Adjuntar
          </button>
        </form>
      </.modal>

      <%!-- Reason bottom sheet (§4, mobile). Picking a reason justifies the
           absence; "No sé por qué" keeps it as a plain absence. --%>
      <div :if={@reason_sheet_attendance} class="fixed inset-0 z-50 lg:hidden">
        <button
          type="button"
          phx-click="close_reason_sheet"
          aria-label="Cerrar"
          class="absolute inset-0 bg-black/45"
        ></button>
        <div class="absolute inset-x-0 bottom-0 border-t-2 border-base-content bg-base-100 p-4 pb-[calc(1rem+env(safe-area-inset-bottom))]">
          <div class="text-[19px] font-bold">
            ¿Sabes por qué faltó {@reason_sheet_attendance.profile.name |> String.split() |> hd()}?
          </div>
          <p class="mb-3.5 mt-1 text-[13px] leading-snug text-base-content/70">
            Con un motivo la falta queda como justificada. Sin motivo, cuenta como ausencia.
          </p>
          <div class="flex flex-wrap gap-2">
            <button
              :for={{value, label} <- @absence_reasons}
              type="button"
              phx-click="pick_reason"
              phx-value-id={@reason_sheet_attendance.id}
              phx-value-reason={value}
              class={[
                "min-h-11 rounded-[7px] border px-3.5 text-[13px] font-bold",
                (@reason_sheet_attendance.absence_reason_id == value &&
                   "border-[#ffc4b8] bg-[#fff2ef] text-[#7c1405]") ||
                  "border-base-300 bg-base-100"
              ]}
            >
              {label}
            </button>
          </div>
          <div class="mt-3.5 flex items-center justify-between gap-3 border-t border-base-200 pt-3.5">
            <button
              type="button"
              phx-click="pick_reason"
              phx-value-id={@reason_sheet_attendance.id}
              phx-value-reason=""
              class="text-sm font-bold text-primary"
            >
              No sé por qué
            </button>
            <span class="text-xs text-base-content/70">Se guarda como ausente</span>
          </div>
        </div>
      </div>

      <GroupSwitcher.sheet
        open={@group_switcher_open}
        rows={@sidebar_groups}
        current_group_id={@group.id}
        kind={:patch}
      />
    </Layouts.dashboard>
    """
  end
end
