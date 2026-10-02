defmodule SgAdmin.LocalDate do
  @moduledoc """
  "Today" and "now" in the church's local time, instead of UTC.

  The server runs on UTC, but week/day boundaries (meeting weeks, task due
  dates, "hoy") must reflect the church's local calendar day. Bogotá does not
  observe daylight saving time, so a fixed offset is sufficient.
  """

  @utc_offset_hours -5

  @spec today() :: Date.t()
  def today do
    now() |> DateTime.to_date()
  end

  @doc "The local calendar day a UTC timestamp falls on."
  @spec from_utc(DateTime.t()) :: Date.t()
  def from_utc(%DateTime{} = datetime) do
    datetime |> DateTime.add(@utc_offset_hours, :hour) |> DateTime.to_date()
  end

  @spec now() :: DateTime.t()
  def now do
    DateTime.utc_now() |> DateTime.add(@utc_offset_hours, :hour)
  end
end
