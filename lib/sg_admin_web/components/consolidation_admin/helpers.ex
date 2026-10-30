defmodule SgAdminWeb.ConsolidationAdmin.Helpers do
  @moduledoc """
  Small view helpers shared by the follow-up route admin components.
  """
  use SgAdminWeb, :html

  @doc "Admin URL of a route (`track`) on one of its tabs."
  def track_path(id, tab \\ "stages"), do: ~p"/admin/consolidation?track=#{id}&tab=#{tab}"

  def active_stages(track),
    do: track.stages |> Enum.reject(& &1.archived_at) |> Enum.sort_by(& &1.position)

  def initials(name) do
    name |> String.split() |> Enum.take(2) |> Enum.map_join(&String.first/1) |> String.upcase()
  end

  @weekdays [
    {1, "Lunes"},
    {2, "Martes"},
    {3, "Miércoles"},
    {4, "Jueves"},
    {5, "Viernes"},
    {6, "Sábado"},
    {7, "Domingo"}
  ]

  @doc "`{number, name}` for each weekday, Monday first — the report day selector."
  def weekdays, do: @weekdays

  def plural(1, one, _many), do: "1 #{one}"
  def plural(n, _one, many), do: "#{n} #{many}"
end
