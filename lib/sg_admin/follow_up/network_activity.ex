defmodule SgAdmin.FollowUp.NetworkActivity do
  @moduledoc """
  What a supervisor sees of the people under them: the last activity date
  per leader (Gente › Líderes) and upcoming birthdays (Hoy). Scope comes from `Activity`'s read
  policy and `Membership`'s, so nothing here re-checks permissions.
  """
  require Ash.Query

  alias SgAdmin.FollowUp
  alias SgAdmin.Groups

  @kinds [:note, :call, :visit, :message]

  @doc "`%{profile_id => date}` of each profile's latest contact activity in the last `days` days."
  def last_activity(actor, profile_ids, today, days \\ 60) do
    FollowUp.list_activities!(
      actor: actor,
      query: [
        filter: [
          kind: [in: @kinds],
          created_by_id: [in: profile_ids],
          occurred_on: [gte: Date.add(today, -days)]
        ],
        sort: [occurred_on: :desc]
      ]
    )
    |> Enum.reduce(%{}, &Map.put_new(&2, &1.created_by_id, &1.occurred_on))
  end

  @doc "People in the actor's subtree whose birthday falls in the next `days` days, soonest first."
  def birthdays(actor, today, days \\ 30) do
    Groups.list_group_memberships!(
      actor: actor,
      query: [filter: [active: true, approval_status: :approved], load: [:profile]]
    )
    |> Enum.map(& &1.profile)
    |> Enum.uniq_by(& &1.id)
    |> Enum.filter(&match?(%Date{}, &1.date_of_birth))
    |> Enum.map(&{&1, next_birthday(&1.date_of_birth, today)})
    |> Enum.filter(fn {_, on} -> Date.diff(on, today) < days end)
    |> Enum.sort_by(fn {p, on} -> {Date.to_gregorian_days(on), p.name} end)
  end

  @doc "Next occurrence of `dob`'s day/month on or after `today`; Feb 29 falls on Feb 28 in common years."
  def next_birthday(%Date{} = dob, %Date{} = today) do
    this_year = on_year(dob, today.year)
    if Date.compare(this_year, today) == :lt, do: on_year(dob, today.year + 1), else: this_year
  end

  defp on_year(dob, year) do
    case Date.new(year, dob.month, dob.day) do
      {:ok, date} -> date
      {:error, _} -> Date.new!(year, 2, 28)
    end
  end
end
