defmodule SgAdminWeb.AttendanceLive do
  use SgAdminWeb, :live_view
  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdminWeb.Helpers.{EventScope, GroupTrackedEvents}

  @absence_reasons [
    {:illness, "Enfermedad"},
    {:travel, "Viaje"},
    {:work_or_study, "Trabajo/Estudio"},
    {:family, "Familiar"},
    {:other, "Otro"}
  ]

  # Event-first entry (`/events/:event_id/attendance`): the event is fixed by
  # the route, the group comes from `?viewing_group_id`. Reached from an
  # event's dashboard.
  def mount(%{"event_id" => event_id}, _session, socket) do
    actor = socket.assigns.current_user
    event = Groups.get_event!(event_id, actor: actor, load: [group: [:parent], organization: []])

    {:ok, assign(socket, entry: :event, event: event, events: [event], attachable_group_id: nil)}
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
       attachable_group_id: nil
     )}
  end

  def handle_params(params, _uri, socket) do
    actor = socket.assigns.current_user
    {event, group} = resolve_event_and_group(socket.assigns.entry, params, socket, actor)

    handle_params_with_group(group, event, event && event.id, params, actor, socket)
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

  defp resolve_event_and_group(:group, params, socket, _actor) do
    events = socket.assigns.events
    event = Enum.find(events, &(&1.id == params["event_id"])) || List.first(events)

    {event, socket.assigns.group}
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
       week_date: Date.beginning_of_week(Date.utc_today()),
       page_title: "Asistencia — #{group.name}",
       attendances: [],
       attendance_groups: [],
       attachable_groups: [],
       switchable_attendance_groups: [],
       group_progress: [],
       total_visitor_count: 0,
       current_mag: nil,
       member_history: %{},
       leads_directly?: true,
       group_leader_name: nil
     )}
  end

  defp handle_params_with_group(group, event, event_id, params, actor, socket) do
    socket =
      assign(socket,
        group: group,
        event: event,
        organizer?: event.group_id == group.id,
        leads_directly?: leads_directly?(group, actor),
        group_leader_name: group_leader_name(group, actor),
        page_title: "Asistencia — #{group.name}"
      )

    {week_date, meeting} =
      case params["week"] do
        nil ->
          week_date = Date.beginning_of_week(Date.utc_today())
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
           Date.beginning_of_week(Date.utc_today()),
           event_id,
           actor
         ) do
      nil ->
        case Groups.generate_event_meeting(event, actor: actor) do
          {:ok, _event} ->
            SgAdmin.Groups.Actions.GetOrCreateCurrentMeeting.find(
              group.id,
              Date.beginning_of_week(Date.utc_today()),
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
    {:noreply, push_patch(socket, to: attendance_path(socket.assigns, event_id: event_id))}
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

  def handle_event("jump_to_week", %{"week" => date_string}, socket) do
    case Date.from_iso8601(date_string) do
      {:ok, date} ->
        {:noreply, push_patch(socket, to: attendance_path(socket.assigns, week: date))}

      {:error, _} ->
        {:noreply, socket}
    end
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
    {:noreply,
     update_attendance(
       socket,
       attendance_id,
       %{status: status, absence_reason: nil, absence_reason_note: nil},
       &Groups.set_attendance_status!/3
     )}
  end

  # Picking a reason promotes an absent row to `:justified`; clearing it
  # (empty option) demotes it back to plain `:absent`.
  def handle_event("set_absence_reason", %{"id" => attendance_id, "value" => ""}, socket) do
    {:noreply,
     update_attendance(
       socket,
       attendance_id,
       %{status: :absent, absence_reason: nil, absence_reason_note: nil},
       &Groups.set_attendance_status!/3
     )}
  end

  def handle_event("set_absence_reason", %{"id" => attendance_id, "value" => reason}, socket) do
    {:noreply,
     update_attendance(
       socket,
       attendance_id,
       %{status: :justified, absence_reason: reason},
       &Groups.set_attendance_status!/3
     )}
  end

  def handle_event(
        "set_absence_reason_note",
        %{"id" => attendance_id, "value" => note},
        socket
      ) do
    {:noreply, update_attendance(socket, attendance_id, %{absence_reason_note: note})}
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
    case SgAdmin.Groups.Checks.ActorProfile.id(actor) do
      nil ->
        false

      profile_id ->
        Groups.list_groups_led_by!(
          actor: actor,
          query: [filter: [id: group.id, leaders: [id: profile_id]]]
        ) != []
    end
  end

  defp group_leader_name(group, actor) do
    Groups.list_group_memberships!(
      actor: actor,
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
      member_history: member_history(group, actor)
    )
  end

  # Per-member recent history (last-6 strip + %) shown alongside each roster
  # row. Reuses `MemberAttendanceReport` — for now it aggregates across the
  # group's meetings regardless of event; Etapa 3 scopes reports by event.
  defp member_history(group, actor) do
    SgAdmin.Groups.MemberAttendanceReport.by_member(group, actor)
    |> Map.fetch!(:rows)
    |> Map.new(&{&1.membership.profile_id, &1})
  end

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
      switchable_attendance_groups: switchable_attendance_groups
    )
  end

  # An organization-scoped event can have every one of its ~200+ small
  # groups attached to the same meeting. Rather than asking `Ash.can?` once
  # per attached group (an ancestor walk each time), resolve the actor's own
  # led groups in a single query, then walk each attached group's `parent_id`
  # chain against an in-memory id -> parent_id map built from one org-wide
  # projection — no per-group queries either way.
  @max_hops 10

  defp managed_attendance_groups(attendance_groups, organization_id, actor) do
    profile_id = SgAdmin.Groups.Checks.ActorProfile.id(actor)

    cond do
      SgAdmin.Groups.Checks.ActorIsAdmin.match?(actor, nil, []) ->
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
      SgAdmin.Groups.Checks.ActorIsAdmin.match?(actor, nil, []) ->
        group_ids

      is_nil(SgAdmin.Groups.Checks.ActorProfile.id(actor)) ->
        []

      true ->
        profile_id = SgAdmin.Groups.Checks.ActorProfile.id(actor)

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
      actor = socket.assigns.current_user
      attendances_by_group = Enum.group_by(socket.assigns.attendances, &source_group_id/1)
      group_ids = Enum.map(reporting_groups, & &1.group_id)

      leaders_by_group_id =
        Groups.list_group_memberships!(
          actor: actor,
          query: [filter: [group_id: [in: group_ids], role: :leader]],
          load: [:profile]
        )
        |> Map.new(&{&1.group_id, &1.profile.name})

      group_progress =
        reporting_groups
        |> Enum.map(fn attendance_group ->
          group_attendances = Map.get(attendances_by_group, attendance_group.group_id, [])

          %{
            id: attendance_group.group_id,
            name: attendance_group.group.name,
            leader_name: Map.get(leaders_by_group_id, attendance_group.group_id),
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

  defp initials(name) do
    name
    |> String.split(~r/\s+/, trim: true)
    |> Enum.take(2)
    |> Enum.map(&String.first/1)
    |> Enum.join()
    |> String.upcase()
  end

  defp count_by_status(attendances, status), do: Enum.count(attendances, &(&1.status == status))

  defp marked_pct([]), do: 0

  defp marked_pct(attendances) do
    marked = Enum.count(attendances, &(&1.status != :unmarked))
    round(marked / length(attendances) * 100)
  end

  defp group_report_status(%{total: 0}), do: :empty

  defp group_report_status(%{unmarked: unmarked, total: total}) when unmarked == total,
    do: :not_started

  defp group_report_status(%{unmarked: 0}), do: :complete
  defp group_report_status(_progress), do: :in_progress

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

  defp history_strip(%{statuses: statuses}), do: Enum.take(statuses, -6)

  defp history_dot_class(:present), do: "bg-neutral"
  defp history_dot_class(:justified), do: "bg-warning"
  defp history_dot_class(:absent), do: "bg-error"
  defp history_dot_class(_unmarked), do: "bg-base-300"

  defp history_percent(%{percent: nil}), do: "—"
  defp history_percent(%{percent: percent}), do: "#{round(percent)}%"

  defp group_status_badge_class(:complete), do: "badge-success"
  defp group_status_badge_class(:in_progress), do: "badge-warning"
  defp group_status_badge_class(:not_started), do: "badge-ghost"
  defp group_status_badge_class(:empty), do: "badge-ghost"

  defp group_status_label(:complete), do: "Completo"
  defp group_status_label(:in_progress), do: "En progreso"
  defp group_status_label(:not_started), do: "Sin reportar"
  defp group_status_label(:empty), do: "Sin miembros"

  defp grouped_attendances(attendances) do
    Enum.chunk_by(attendances, &source_label/1)
  end

  defp group_label(group) do
    if group.parent, do: "#{group.name} · #{group.parent.name}", else: group.name
  end

  # When the event has its own title, the group name is a secondary line
  # (small, muted) under it; otherwise the group name carries the page's
  # main heading weight.
  defp group_label_class(%{title: title}) when not is_nil(title), do: "text-sm opacity-60"
  defp group_label_class(_event), do: "text-xl font-bold"

  defp status_pill_class(current, target, color) do
    if current == target do
      "btn btn-sm rounded-full #{color}"
    else
      "btn btn-sm btn-outline rounded-full"
    end
  end

  # The Ausente button reads as "on" for both a plain absence and a justified
  # one (justified is reached through it), tinted differently for each.
  defp absent_pill_class(:absent), do: "btn btn-sm rounded-full btn-error"
  defp absent_pill_class(:justified), do: "btn btn-sm rounded-full btn-warning"
  defp absent_pill_class(_status), do: "btn btn-sm btn-outline rounded-full"

  # Group-first entry, group contributes to no tracked event yet.
  def render(%{entry: :group, event: nil} = assigns) do
    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      page_title={@group.name}
    >
      <div class="card bg-base-100 shadow-sm max-w-lg mx-auto">
        <div class="card-body gap-4">
          <h1 class="text-xl font-bold">{@group.name}</h1>
          <.link navigate={~p"/groups/#{@group.id}/dashboard"} class="link text-sm opacity-60">
            Ver panel del grupo
          </.link>
          <p class="opacity-60 text-sm py-6 text-center">
            Este grupo todavía no tiene ningún evento con seguimiento de asistencia.
          </p>
        </div>
      </div>
    </Layouts.dashboard>
    """
  end

  def render(assigns) do
    assigns = assign(assigns, :absence_reasons, @absence_reasons)

    ~H"""
    <Layouts.dashboard
      flash={@flash}
      current_profile={@current_profile}
      person_preview={@person_preview}
      page_title={@group.name}
    >
      <div
        :if={not @leads_directly? && @group_leader_name}
        class="max-w-3xl mx-auto mb-3 rounded-box border border-warning/40 bg-warning/10 px-4 py-2 text-sm"
      >
        Estás marcando en nombre de <strong>{@group_leader_name}</strong>.
        El registro queda con tu nombre.
      </div>
      <div class="card bg-base-100 shadow-sm max-w-3xl mx-auto">
        <div class="card-body gap-5">
          <div class="flex flex-col sm:flex-row sm:items-start justify-between gap-4">
            <div>
              <p class="text-xs font-semibold tracking-wide text-primary uppercase">
                Toma de asistencia
              </p>

              <form
                :if={@entry == :group && length(@events) > 1}
                id="pick_event_form"
                phx-change="pick_event"
                class="mb-1"
              >
                <select name="event_id" class="select select-sm font-bold text-base">
                  <option :for={e <- @events} value={e.id} selected={e.id == @event.id}>
                    {e.title || @group.name}
                  </option>
                </select>
              </form>

              <h1
                :if={@event.title && (@entry != :group || length(@events) <= 1)}
                class="text-xl font-bold"
              >
                {@event.title}
              </h1>

              <p class="text-xs opacity-60 mt-0.5 flex flex-wrap items-center gap-2">
                <span>{event_when(@week_date, @event)}</span>
                <span :if={group_type_name(@group)} class="badge badge-ghost badge-sm">
                  {group_type_name(@group)}
                </span>
                <span :if={@event.defines_presence?} class="badge badge-primary badge-sm">
                  define presencia
                </span>
              </p>

              <div :if={length(@switchable_attendance_groups) > 1} class="dropdown">
                <div
                  tabindex="0"
                  role="button"
                  class={["btn btn-ghost btn-sm px-2 -ml-2 normal-case", group_label_class(@event)]}
                >
                  {group_label(@group)}
                  <span class="opacity-60">▾</span>
                </div>
                <ul
                  tabindex="0"
                  class="dropdown-content menu bg-base-100 rounded-box z-10 w-52 p-2 shadow-sm"
                >
                  <li :for={attendance_group <- @switchable_attendance_groups}>
                    <.link patch={attendance_path(assigns, group_id: attendance_group.group_id)}>
                      <span :if={attendance_group.group_id == @group.id}>✓</span>
                      {attendance_group.group.name}
                    </.link>
                  </li>
                </ul>
              </div>

              <p :if={length(@switchable_attendance_groups) <= 1} class={group_label_class(@event)}>
                {group_label(@group)}
              </p>
              <button
                :if={@meeting && @organizer?}
                type="button"
                onclick="attached_groups_modal.showModal()"
                class="link link-hover text-xs opacity-60 mt-1"
              >
                Grupos adjuntos
              </button>
            </div>
            <div class="text-left sm:text-right text-sm shrink-0">
              <p class="opacity-60">Semana de la reunión</p>
              <div class="flex items-center gap-2 sm:justify-end mt-1">
                <.link
                  patch={attendance_path(assigns, week: Date.add(@week_date, -7))}
                  class="btn btn-ghost btn-xs"
                >
                  ‹
                </.link>
                <span class="font-semibold">
                  {Calendar.strftime(event_date(@week_date, @event), "%d %b %Y")}
                </span>
                <.link
                  patch={attendance_path(assigns, week: Date.add(@week_date, 7))}
                  class="btn btn-ghost btn-xs"
                >
                  ›
                </.link>
              </div>
              <form phx-change="jump_to_week" id="jump_to_week_form" class="mt-1">
                <input
                  type="date"
                  name="week"
                  value={@week_date}
                  class="input input-xs w-full sm:w-auto"
                />
              </form>
            </div>
          </div>

          <div :if={@meeting} class="flex flex-col gap-2">
            <div class="flex items-center justify-between gap-3 text-sm">
              <span class="opacity-60">
                {count_by_status(@attendances, :present) + count_by_status(@attendances, :absent) +
                  count_by_status(@attendances, :justified)} de {length(@attendances)} marcados
              </span>
              <button
                :if={count_by_status(@attendances, :unmarked) > 0}
                type="button"
                phx-click="mark_all_present"
                class="btn btn-sm btn-outline"
              >
                Todos presentes
              </button>
            </div>
            <div class="h-0.75 w-full rounded-full bg-base-200 overflow-hidden">
              <div
                class="h-full bg-primary transition-all"
                style={"width: #{marked_pct(@attendances)}%"}
              >
              </div>
            </div>
          </div>

          <div :if={is_nil(@meeting) && @event.group_id} class="text-center py-10">
            <p class="opacity-60 mb-4">No hay una reunión para esta semana todavía.</p>
            <button type="button" phx-click="create_meeting_for_week" class="btn btn-primary btn-sm">
              Crear reunión para esta fecha
            </button>
          </div>

          <div
            :if={is_nil(@meeting) && is_nil(@event.group_id) && !@current_profile.admin}
            class="text-center py-10"
          >
            <p class="opacity-60">
              Esta reunión combina varios grupos de la organización y se genera automáticamente
              cada semana. Si falta la de esta fecha, contacta a un administrador.
            </p>
          </div>

          <div
            :if={is_nil(@meeting) && is_nil(@event.group_id) && @current_profile.admin}
            class="text-center py-10"
          >
            <p class="opacity-60 mb-4">
              Esta reunión combina varios grupos de la organización y no se generó para esta
              fecha (por ejemplo, si el servidor no estaba activo esa semana).
            </p>
            <button type="button" phx-click="create_meeting_for_week" class="btn btn-primary btn-sm">
              Generar reunión para esta fecha
            </button>
          </div>

          <div
            :if={@meeting}
            class={[
              "grid grid-cols-2 sm:grid-cols-4 gap-3",
              if(@organizer? && @group_progress != [] && @event.allow_visitors?,
                do: "sm:grid-cols-5",
                else: ""
              )
            ]}
          >
            <div class="rounded-box bg-base-200 p-3">
              <p class="text-xs opacity-60">Presentes</p>
              <p class="text-lg font-bold text-success">
                {count_by_status(@attendances, :present)}
              </p>
            </div>
            <div class="rounded-box bg-base-200 p-3">
              <p class="text-xs opacity-60">Ausentes</p>
              <p class="text-lg font-bold text-error">
                {count_by_status(@attendances, :absent)}
              </p>
            </div>
            <div class="rounded-box bg-base-200 p-3">
              <p class="text-xs opacity-60">Justificados</p>
              <p class="text-lg font-bold text-warning">
                {count_by_status(@attendances, :justified)}
              </p>
            </div>
            <div class="rounded-box bg-base-200 p-3">
              <p class="text-xs opacity-60">Sin marcar</p>
              <p class="text-lg font-bold">{count_by_status(@attendances, :unmarked)}</p>
            </div>
            <div
              :if={@organizer? && @group_progress != [] && @event.allow_visitors?}
              class="rounded-box bg-base-200 p-3"
            >
              <p class="text-xs opacity-60">Visitas</p>
              <p class="text-lg font-bold">{@total_visitor_count}</p>
            </div>
          </div>

          <div
            :if={@meeting && @organizer? && @group_progress != []}
            class="flex items-center justify-between text-sm"
          >
            <p class="opacity-60">
              {Enum.count(@group_progress, &(group_report_status(&1) == :complete))} de {length(
                @group_progress
              )} grupos completos
            </p>
          </div>

          <ul
            :if={@meeting && @organizer? && @group_progress != []}
            class="rounded-box border border-base-200 divide-y divide-base-200"
          >
            <li :for={progress <- @group_progress} class="p-2">
              <.link
                patch={attendance_path(assigns, group_id: progress.id)}
                class="flex flex-col sm:flex-row sm:items-center justify-between gap-2 sm:gap-3 px-2 py-2 rounded-box hover:bg-base-200"
              >
                <div>
                  <p class="font-medium">{progress.name}</p>
                  <p :if={progress.leader_name} class="text-xs opacity-60">
                    Líder: {progress.leader_name}
                  </p>
                </div>

                <div class="flex items-center gap-3">
                  <div :if={progress.total > 0} class="text-xs opacity-60 text-right">
                    <span class="text-success font-semibold">{progress.present}</span>
                    P · <span class="text-error font-semibold">{progress.absent}</span>
                    A · <span class="text-warning font-semibold">{progress.justified}</span>
                    J
                  </div>
                  <span class={["badge", group_status_badge_class(group_report_status(progress))]}>
                    <span :if={progress.total > 0}>{progress.total - progress.unmarked}/{progress.total}</span>
                    {group_status_label(group_report_status(progress))}
                  </span>
                </div>
              </.link>
            </li>
          </ul>

          <div
            :if={@meeting && (!@organizer? || @group_progress == [])}
            class="rounded-box border border-base-200 divide-y divide-base-200"
          >
            <div :for={group_attendances <- grouped_attendances(@attendances)}>
              <h3
                :if={length(grouped_attendances(@attendances)) > 1}
                class="text-xs font-semibold uppercase opacity-60 px-4 pt-3"
              >
                {source_label(hd(group_attendances))}
              </h3>

              <ul class="divide-y divide-base-200">
                <li :for={attendance <- group_attendances} class="px-4 py-3">
                  <div class="flex flex-col sm:flex-row sm:items-center justify-between gap-3">
                    <div class="flex items-center gap-3">
                      <div class="avatar avatar-placeholder">
                        <div class="bg-neutral text-neutral-content rounded-full w-9">
                          <span class="text-xs">{initials(attendance.profile.name)}</span>
                        </div>
                      </div>
                      <div>
                        <.person_link profile={attendance.profile} />
                        <div
                          :if={@member_history[attendance.profile.id]}
                          class="flex items-center gap-1.5 mt-0.5"
                        >
                          <span
                            :for={status <- history_strip(@member_history[attendance.profile.id])}
                            class={["inline-block size-2 rounded-xs", history_dot_class(status)]}
                          />
                          <span class="text-xs opacity-60 tabular-nums ml-1">
                            {history_percent(@member_history[attendance.profile.id])}
                          </span>
                        </div>
                      </div>
                    </div>

                    <div class="grid grid-cols-2 sm:flex gap-2">
                      <button
                        type="button"
                        phx-click="set_status"
                        phx-value-id={attendance.id}
                        phx-value-status="present"
                        class={status_pill_class(attendance.status, :present, "btn-success")}
                      >
                        Presente
                      </button>
                      <button
                        type="button"
                        phx-click="set_status"
                        phx-value-id={attendance.id}
                        phx-value-status="absent"
                        class={absent_pill_class(attendance.status)}
                      >
                        Ausente
                      </button>
                    </div>
                  </div>

                  <form
                    :if={attendance.status in [:absent, :justified]}
                    id={"reason_form_#{attendance.id}"}
                    class="mt-2 sm:ml-12 flex flex-wrap gap-2 items-center bg-base-200/50 rounded-box p-2"
                  >
                    <select
                      phx-change="set_absence_reason"
                      phx-value-id={attendance.id}
                      name="absence_reason"
                      class="select select-sm w-52"
                    >
                      <option value="" selected={is_nil(attendance.absence_reason)}>
                        Sin motivo — ausente
                      </option>
                      <option
                        :for={{value, label} <- @absence_reasons}
                        value={value}
                        selected={attendance.absence_reason == value}
                      >
                        {label}
                      </option>
                    </select>
                    <input
                      type="text"
                      phx-blur="set_absence_reason_note"
                      phx-value-id={attendance.id}
                      name="absence_reason_note"
                      value={attendance.absence_reason_note}
                      placeholder="Detalle del motivo"
                      class="input input-sm flex-1 min-w-40"
                    />
                  </form>
                </li>
              </ul>
            </div>
          </div>

          <div
            :if={@meeting && (!@organizer? || @group_progress == [])}
            class="grid grid-cols-1 sm:grid-cols-2 gap-6"
          >
            <div :if={@current_mag && @event.allow_visitors?}>
              <label class="label" for="visitor_count">Visitas / invitados</label>
              <div class="join">
                <button
                  type="button"
                  phx-click="adjust_visitor_count"
                  phx-value-delta="-1"
                  class="btn btn-sm join-item"
                >
                  −
                </button>
                <span class="btn btn-sm join-item pointer-events-none">
                  {@current_mag.visitor_count}
                </span>
                <button
                  type="button"
                  phx-click="adjust_visitor_count"
                  phx-value-delta="1"
                  class="btn btn-sm join-item"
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

            <div>
              <label class="label" for="notes">Notas de la reunión (opcional)</label>
              <textarea
                id="notes"
                name="value"
                phx-blur="update_notes"
                placeholder="Ej: se compartió testimonio, próxima semana en otra casa…"
                class="textarea textarea-sm w-full"
              >{@meeting.notes}</textarea>
            </div>
          </div>

          <div
            :if={@meeting && (!@organizer? || @group_progress == [])}
            class="flex flex-col sm:flex-row sm:items-center justify-between gap-2 text-sm"
          >
            <p :if={count_by_status(@attendances, :unmarked) > 0} class="opacity-60">
              Faltan {count_by_status(@attendances, :unmarked)} miembro(s) por marcar
            </p>
            <p :if={count_by_status(@attendances, :unmarked) == 0} class="opacity-60">
              Todos los miembros han sido marcados
            </p>
            <.link navigate={~p"/groups/#{@group.id}/members"} class="link text-sm">
              Miembros del grupo
            </.link>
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
              <span :if={attendance_group.group_id == @group.id} class="opacity-60 text-xs">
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
          <select name="group_id" phx-change="select_attachable_group" class="select select-sm flex-1">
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
    </Layouts.dashboard>
    """
  end
end
