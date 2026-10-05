defmodule SgAdmin.Groups.TrackedEvents do
  @moduledoc """
  Which attendance-tracking `Event`s a `Group` contributes to: its own events
  plus the shared ancestor/organization events reached via
  `AncestorSharedEventByType`.

  `resolve/2` is the write path used by the group pages — it generates (and
  attaches the group to) each shared event's current-week `Meeting` on
  demand. `applicable/2` and `trackable?/2` answer the same question without
  that side effect, for reports and group pickers.
  """
  alias SgAdmin.Groups
  alias SgAdmin.Groups.Queries.AncestorSharedEventByType

  @doc """
  Returns `{events, shared_event_ids}` — `events` deduplicated (shared
  events first, then the group's own), `shared_event_ids` a `MapSet` used
  to tell shared and own events apart (e.g. to pass `viewing_group_id` on
  a shared event's attendance link).
  """
  def resolve(group, actor) do
    shared_events = attached_shared_events(group, actor)
    shared_event_ids = MapSet.new(shared_events, & &1.id)

    events = Enum.uniq_by(shared_events ++ own_events(group, actor: actor), & &1.id)

    {events, shared_event_ids}
  end

  @doc """
  Every tracked event `group` contributes to (shared first, then its own),
  with `:group` and `:organization` loaded. Read-only: never generates a
  `Meeting`. Takes the same `actor:`/`authorize?:` options as an Ash read.
  """
  def applicable(group, opts) do
    (shared_events(group) ++ own_events(group, opts))
    |> Enum.uniq_by(& &1.id)
    |> Ash.load!([:group, :organization], opts)
  end

  @doc """
  Whether `group` has any attendance-taking event to offer, without
  generating a `Meeting`. Filters umbrella groups (a Red, a Zona) out of
  pickers: they never take attendance themselves, so listing them is a dead
  end.
  """
  def trackable?(group, actor) do
    own_events(group, actor: actor) != [] or shared_events(group) != []
  end

  defp own_events(group, opts) do
    Groups.list_events!(
      Keyword.take(opts, [:actor, :authorize?]) ++
        [query: [filter: [group_id: group.id, tracks_attendance?: true]]]
    )
  end

  defp shared_events(group) do
    AncestorSharedEventByType.find_with_org_fallback(
      group.parent_id,
      group.group_type_id,
      group.organization_id
    )
  end

  defp attached_shared_events(group, actor) do
    case already_attached_events(group, actor) do
      [] -> generate_and_attach(group, actor)
      events -> events
    end
  end

  defp already_attached_events(group, actor) do
    week_date = Date.beginning_of_week(SgAdmin.LocalDate.today())

    Groups.list_meeting_attendance_groups!(
      actor: actor,
      query: [
        filter: [group_id: group.id, meeting: [week_date: week_date, event_id: [is_nil: false]]]
      ],
      load: [meeting: [:event]]
    )
    |> Enum.map(& &1.meeting.event)
  end

  defp generate_and_attach(group, actor) do
    with events when events != [] <- shared_events(group),
         true <- Groups.can_update_group?(actor, group) do
      Enum.each(events, &Groups.generate_event_meeting!(&1, actor: actor, authorize?: false))
      events
    else
      _ -> []
    end
  end
end
