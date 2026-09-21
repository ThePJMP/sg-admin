defmodule SgAdminWeb.Helpers.GroupTrackedEvents do
  @moduledoc """
  Resolves the set of active, tracked `Event`s a `Group` currently
  contributes attendance to — its own events plus any shared ancestor/
  organization events reached via `AncestorSharedEventByType` — generating
  (and attaching this group to) each shared event's current-week `Meeting`
  on demand. Shared with `GroupAttendanceLive` (redirect/picker) and
  `HomeLive` (per-event summary cards), so both pages agree on which
  events belong to a group without reimplementing the walk twice.
  """
  alias SgAdmin.Groups
  require Ash.Query

  @doc """
  Returns `{events, shared_event_ids}` — `events` deduplicated (shared
  events first, then the group's own), `shared_event_ids` a `MapSet` used
  to tell shared and own events apart (e.g. to pass `viewing_group_id` on
  a shared event's attendance link).
  """
  def resolve(group, actor) do
    shared_events = attached_shared_events(group, actor)
    shared_event_ids = MapSet.new(shared_events, & &1.id)

    own_events =
      Groups.list_events!(
        actor: actor,
        query: [filter: [group_id: group.id, tracks_attendance?: true]]
      )

    events = Enum.uniq_by(shared_events ++ own_events, & &1.id)

    {events, shared_event_ids}
  end

  @doc """
  The attendance-taking path for `event` taken in the context of `group` —
  always group-first now (`AttendanceLive` renders the roster with an event
  `<select>` in the header). `shared_event_ids` is kept in the signature for
  callers that still branch on it elsewhere.
  """
  def attendance_path(event, group, _shared_event_ids) do
    "/groups/#{group.id}/attendance?event_id=#{event.id}"
  end

  defp attached_shared_events(group, actor) do
    case already_attached_events(group, actor) do
      [] -> generate_and_attach(group, actor)
      events -> events
    end
  end

  defp already_attached_events(group, actor) do
    week_date = Date.beginning_of_week(SgAdmin.LocalDate.today())

    SgAdmin.Groups.MeetingAttendanceGroup
    |> Ash.Query.filter(group_id == ^group.id)
    |> Ash.Query.filter(meeting.week_date == ^week_date)
    |> Ash.Query.filter(not is_nil(meeting.event_id))
    |> Ash.Query.load(meeting: [:event])
    |> Ash.read!(actor: actor)
    |> Enum.map(& &1.meeting.event)
  end

  defp generate_and_attach(group, actor) do
    with events when events != [] <-
           SgAdmin.Groups.Queries.AncestorSharedEventByType.find_with_org_fallback(
             group.parent_id,
             group.group_type_id,
             group.organization_id
           ),
         true <- leads_group?(group, actor) do
      Enum.each(events, &Groups.generate_event_meeting!(&1, actor: actor, authorize?: false))
      events
    else
      _ -> []
    end
  end

  defp leads_group?(group, actor) do
    group
    |> Ash.Changeset.for_update(:update, %{}, actor: actor)
    |> Ash.can?(actor)
  end
end
