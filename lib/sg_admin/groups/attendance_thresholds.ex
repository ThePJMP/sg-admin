defmodule SgAdmin.Groups.AttendanceThresholds do
  @moduledoc """
  Single source of truth for the attendance-health thresholds shown across
  every dashboard (`EventDashboardLive`, `GroupDashboardLive`,
  `GroupChildrenDashboardLive`) and report module (`EventAttendanceReport`,
  `MemberAttendanceReport`). Previously each of those five modules hardcoded
  its own `80.0`/`65.0` literals — changing what counts as "low attendance"
  meant editing all five and hoping none drifted. Now they all classify
  through `status/1`.
  """

  @good 80.0
  @regular 65.0

  @doc "The percent at or above which attendance is considered healthy (\"Bien\")."
  def good_threshold, do: @good

  @doc "The percent at or above which attendance is considered acceptable (\"Regular\")."
  def regular_threshold, do: @regular

  @doc "The percent below which attendance triggers a low-attendance alert."
  def low_attendance_threshold, do: @regular

  @doc """
  Classifies a percent (or `nil` for no data yet) into `:pending`, `:good`,
  `:regular`, or `:low`.
  """
  def status(nil), do: :pending
  def status(percent) when percent >= @good, do: :good
  def status(percent) when percent >= @regular, do: :regular
  def status(_percent), do: :low

  @doc "Whether `percent` falls below the low-attendance alert threshold."
  def low_attendance?(nil), do: false
  def low_attendance?(percent), do: percent < @regular
end
