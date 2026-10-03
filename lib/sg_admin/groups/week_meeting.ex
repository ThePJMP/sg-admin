defmodule SgAdmin.Groups.WeekMeeting do
  @moduledoc """
  Finds or creates the `Meeting` an attendance screen works on for a given
  week, and the viewing group's `MeetingAttendanceGroup` row inside it.

  Group-scoped and organization-scoped events differ here: a group-scoped
  event's `Meeting` belongs to one group the actor must already manage, so
  get-or-create is safe; an organization-scoped `Meeting` is shared across
  every attached group, so it can only be generated through the authorized
  `Event.generate_meeting` action (see `SgAdmin.Groups.Checks.ActorManagesGroupRecursively`
  on org-scoped resources falling through to the admin bypass).
  """
  require Ash.Query

  alias SgAdmin.Groups
  alias SgAdmin.Groups.Actions.GetOrCreateCurrentMeeting
  alias SgAdmin.Groups.Changes.GenerateMeetingForEvent
  alias SgAdmin.Groups.MeetingAttendanceGroup

  @doc """
  The `Meeting` of the current week for `event`, as seen from `group`, or
  `nil` when there is none and the actor can't bootstrap it.

  A group-scoped event's current-week `Meeting` always exists on demand —
  `group` is a group the actor already had to manage to be viewing it. An
  organization-scoped event has no per-group `Meeting` to get-or-create:
  minting one keyed on whatever group is being viewed (as
  `get_or_create_current_meeting!` does) would wrongly become that group's
  own private `Meeting` instead of the shared org-wide one, so it is
  bootstrapped the coordinator-gated way (`Groups.generate_event_meeting/2`),
  which a plain group leader isn't authorized to run — in which case this
  returns `nil` (same "no meeting yet" state as a past week).
  """
  def current(%{group_id: group_id} = event, group, actor) when not is_nil(group_id) do
    Groups.get_or_create_current_meeting!(group.id, %{event_id: event.id}, actor: actor)
  end

  def current(event, group, actor) do
    week_date = Date.beginning_of_week(SgAdmin.LocalDate.today())

    case for_week(event, group, week_date, actor) do
      nil ->
        case Groups.generate_event_meeting(event, actor: actor) do
          {:ok, _event} -> for_week(event, group, week_date, actor)
          {:error, _error} -> nil
        end

      meeting ->
        meeting
    end
  end

  @doc """
  The existing `Meeting` of `event` for the week starting at `week_date`
  that `group` participates in, or `nil`. Never creates anything.
  """
  def for_week(event, group, week_date, actor) do
    GetOrCreateCurrentMeeting.find(group.id, week_date, event.id, actor)
  end

  @doc """
  Creates the `Meeting` for `week_date` on demand. Returns `{:ok, meeting}` or
  `{:error, :not_supported}` when the actor can't generate it.

  A group-scoped event's `Meeting` belongs to one group the actor must
  already manage — get-or-create it and attach its descendant
  reporting-type groups, same as any other week.

  An organization-scoped event's `Meeting` has no group to scope creation
  to: attaching every group of the reporting type across the whole
  organization is the same privileged fan-out `Event.generate_meeting`'s
  policy guards, so this goes through that authorized action itself
  (passing `:week_date` to target this particular week) rather than
  replicating the fan-out with `authorize?: false`. A plain leaf-group
  leader gets `{:error, :not_supported}` from the policy check; the
  template only offers the button to admins, so this is a defense-in-depth
  fallback, not the primary gate.
  """
  def create_for_week(%{group_id: group_id} = event, group, week_date, actor)
      when not is_nil(group_id) do
    meeting =
      Groups.get_or_create_current_meeting!(
        group.id,
        %{week_date: week_date, event_id: event.id},
        actor: actor
      )

    :ok = GenerateMeetingForEvent.attach_sources(meeting, event)

    {:ok, meeting}
  end

  def create_for_week(event, group, week_date, actor) do
    with {:ok, _event} <-
           Groups.generate_event_meeting(event, %{week_date: week_date}, actor: actor),
         meeting when not is_nil(meeting) <- for_week(event, group, week_date, actor) do
      {:ok, meeting}
    else
      _ -> {:error, :not_supported}
    end
  end

  @doc """
  The `MeetingAttendanceGroup` that links `group` to `meeting` (its
  attachment row, which carries `visitor_count` and `skipped?`), or `nil`.
  """
  def attendance_group(meeting, group, actor) do
    meeting_id = meeting.id
    group_id = group.id

    MeetingAttendanceGroup
    |> Ash.Query.filter(meeting_id == ^meeting_id and group_id == ^group_id)
    |> Ash.read_one(actor: actor, authorize?: false)
    |> case do
      {:ok, mag} -> mag
      _ -> nil
    end
  end
end
