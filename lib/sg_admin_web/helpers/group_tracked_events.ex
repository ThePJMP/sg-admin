defmodule SgAdminWeb.Helpers.GroupTrackedEvents do
  @moduledoc """
  Web-side companion to `SgAdmin.Groups.TrackedEvents` (which resolves the
  events a group contributes to). Shared with `AttendanceLive`,
  `GroupDashboardLive` and `AttendanceEntryLive`.
  """

  @doc """
  The attendance-taking path for `event` taken in the context of `group` —
  always group-first now (`AttendanceLive` renders the roster with an event
  `<select>` in the header). `shared_event_ids` is kept in the signature for
  callers that still branch on it elsewhere.
  """
  def attendance_path(event, group, _shared_event_ids) do
    "/groups/#{group.id}/attendance?event_id=#{event.id}"
  end
end
