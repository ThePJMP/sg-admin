defmodule SgAdminWeb.Helpers.EsDate do
  @moduledoc """
  Small Spanish date formatting shared across the attendance panels.
  `Calendar.strftime/2` only speaks the default (English) locale and pulling
  in a full CLDR stack is overkill for "25 ago".
  """

  @months {
    "ene",
    "feb",
    "mar",
    "abr",
    "may",
    "jun",
    "jul",
    "ago",
    "sep",
    "oct",
    "nov",
    "dic"
  }

  @doc ~s|Short day + abbreviated month, e.g. `~D[2026-08-25]` -> "25 ago".|
  def short(%Date{day: day, month: month}) do
    "#{day} #{elem(@months, month - 1)}"
  end

  @doc ~s|"semana del 25 ago", or "esta semana" when `date` is the current week.|
  def week_of(%Date{} = date) do
    if Date.compare(Date.beginning_of_week(date), Date.beginning_of_week(Date.utc_today())) == :eq do
      "esta semana"
    else
      "semana del #{short(date)}"
    end
  end
end
