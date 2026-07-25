defmodule SgAdmin.Groups.Actions.AttachDescendantGroupsByType do
  @moduledoc """
  Attaches every descendant of `root_group_id` (walked recursively via
  `parent_id`, see `SgAdmin.Groups.Queries.DescendantGroupsByType`) whose
  `group_type_id` matches `reporting_group_type_id` to `meeting_id` as a
  `MeetingAttendanceGroup`. Already-attached groups are skipped rather than
  erroring, since this can run against a `Meeting` that already has some
  groups attached — only newly matching descendants get attached.

  Shared by `SgAdmin.Groups.Changes.GenerateMeetingForEvent` (the daily
  `AshOban` trigger for recurring `Event`s) and by the manual one-off
  "attach groups of this type" control on `AttendanceLive`.
  """
  require Ash.Query

  def call(meeting_id, root_group_id, reporting_group_type_id) do
    already_attached =
      SgAdmin.Groups.MeetingAttendanceGroup
      |> Ash.Query.filter(meeting_id == ^meeting_id)
      |> Ash.read!(authorize?: false)
      |> MapSet.new(& &1.group_id)

    root_group_id
    |> SgAdmin.Groups.Queries.DescendantGroupsByType.find(reporting_group_type_id)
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
