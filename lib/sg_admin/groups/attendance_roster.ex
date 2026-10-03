defmodule SgAdmin.Groups.AttendanceRoster do
  @moduledoc """
  The roster shown while capturing attendance for one group of a `Meeting`.
  """
  alias SgAdmin.Groups
  alias SgAdmin.Groups.AttendanceNetwork
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup
  alias SgAdmin.Groups.EventAttendanceReport

  @doc """
  The `Attendance` rows of `meeting` that `group` captures, sorted by source
  roster and name. The organizer (the group the meeting belongs to) sees
  every row; any other group sees the rows sourced from it plus those of
  profiles that are active members there but whose row was claimed by another
  group (e.g. a leader who is also a member of a parent group that was
  attached to the meeting first).
  """
  def list(meeting, group, actor, managed_group_ids) do
    attendances =
      Groups.list_meeting_attendances!(
        actor: actor,
        query: [filter: [meeting_id: meeting.id]],
        load: [
          :profile,
          :reason,
          source_meeting_attendance_group: [:group],
          source_meeting_attendance_title: [:title]
        ]
      )

    attendances
    |> restrict_to_group(meeting.group_id == group.id, group, actor, managed_group_ids)
    |> Enum.sort_by(&{AttendanceNetwork.source_label(&1), &1.profile.name})
  end

  defp restrict_to_group(attendances, true, _group, _actor, _managed_group_ids), do: attendances

  defp restrict_to_group(attendances, false, group, actor, managed_group_ids) do
    member_profile_ids =
      Groups.list_group_memberships!(
        actor: actor,
        context: %{ActorManagesMembershipGroup.context_key() => managed_group_ids},
        query: [filter: [group_id: group.id, active: true]]
      )
      |> MapSet.new(& &1.profile_id)

    Enum.filter(
      attendances,
      &(AttendanceNetwork.source_group_id(&1) == group.id or
          MapSet.member?(member_profile_ids, &1.profile_id))
    )
  end

  # Per-member six-week strip + % shown in the roster's "Últimas 6" column.
  # Scoped to the meeting's **event** and covering every contributing group's
  # roster (`EventAttendanceReport`), so a supervisor marking a multi-group
  # meeting sees each person's history, not just their own group's members.
  def member_history(nil, _actor, _managed_group_ids), do: %{}

  def member_history(event, actor, managed_group_ids) do
    EventAttendanceReport.by_member(event, actor,
      weeks: 6,
      managed_group_ids: managed_group_ids
    )
    |> Map.fetch!(:rows)
    |> Map.new(&{&1.membership.profile_id, &1})
  end
end
