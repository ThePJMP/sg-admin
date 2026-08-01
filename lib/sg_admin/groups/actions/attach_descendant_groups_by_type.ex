defmodule SgAdmin.Groups.Actions.AttachDescendantGroupsByType do
  @moduledoc """
  Attaches every descendant of a root scope whose `group_type_id` matches
  `reporting_group_type_id` to `meeting_id` as a `MeetingAttendanceGroup`.
  Already-attached groups are skipped rather than erroring, since this can
  run against a `Meeting` that already has some groups attached — only
  newly matching descendants get attached.

  `call/3` walks down from one `root_group_id` (see
  `SgAdmin.Groups.Queries.DescendantGroupsByType.find/2`) — the group-scoped
  case. `call_for_organization/3` fans out across every root-level `Group`
  in `organization_id` instead (see `find_in_organization/2`) — the
  organization-scoped case, for a shared event rolling up attendance across
  many independent root groups (e.g. every "Red" network).

  Shared by `SgAdmin.Groups.Changes.GenerateMeetingForEvent` (the daily
  `AshOban` trigger for recurring `Event`s) and by the manual one-off
  "attach groups of this type" control on `AttendanceLive`.
  """
  require Ash.Query

  def call(meeting_id, root_group_id, reporting_group_type_id) do
    attach_matching(
      meeting_id,
      SgAdmin.Groups.Queries.DescendantGroupsByType.find(root_group_id, reporting_group_type_id)
    )
  end

  def call_for_organization(meeting_id, organization_id, reporting_group_type_id) do
    attach_matching(
      meeting_id,
      SgAdmin.Groups.Queries.DescendantGroupsByType.find_in_organization(
        organization_id,
        reporting_group_type_id
      )
    )
  end

  defp attach_matching(meeting_id, matching_groups) do
    already_attached =
      SgAdmin.Groups.MeetingAttendanceGroup
      |> Ash.Query.filter(meeting_id == ^meeting_id)
      |> Ash.read!(authorize?: false)
      |> MapSet.new(& &1.group_id)

    matching_groups
    |> Enum.reject(&MapSet.member?(already_attached, &1.id))
    |> Enum.each(&attach_group(meeting_id, &1.id))
  end

  defp attach_group(meeting_id, group_id) do
    SgAdmin.Groups.MeetingAttendanceGroup
    |> Ash.Changeset.for_create(:create, %{meeting_id: meeting_id, group_id: group_id},
      authorize?: false
    )
    |> Ash.create!()
  end
end
