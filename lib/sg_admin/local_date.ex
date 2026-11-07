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
    datetime |> to_local() |> DateTime.to_date()
  end

  @doc "A UTC timestamp shifted to local wall-clock time (still tagged UTC; for display)."
  @spec to_local(DateTime.t()) :: DateTime.t()
  def to_local(%DateTime{} = datetime), do: DateTime.add(datetime, @utc_offset_hours, :hour)

  @spec now() :: DateTime.t()
  def now do
    to_local(DateTime.utc_now())
  end
end
