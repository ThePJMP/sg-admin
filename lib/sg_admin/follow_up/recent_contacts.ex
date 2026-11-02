defmodule SgAdmin.FollowUp.RecentContacts do
  @moduledoc """
  The most recent contact (`:call`/`:visit`/`:message`) that reached each profile
  within a window of weeks. An attempt that did not (`outcome: :not_reached`)
  stays on the timeline but is not a contact, so it is left out here. One definition for every screen that shows
  «Contactado» or silences an alert because someone was already contacted
  (Hoy, Alertas), so they cannot disagree.
  """
  alias SgAdmin.FollowUp

  @doc "profile_id => most recent contact `Activity` inside the last `window_weeks` weeks."
  @spec by_profile([String.t()], pos_integer()) :: %{String.t() => struct()}
  def by_profile([], _window_weeks), do: %{}

  def by_profile(profile_ids, window_weeks) do
    cutoff = Date.add(SgAdmin.LocalDate.today(), -window_weeks * 7)

    FollowUp.list_activities!(
      authorize?: false,
      query: [
        filter: [
          profile_id: [in: profile_ids],
          kind: [in: [:call, :visit, :message]],
          outcome: :reached,
          occurred_on: [greater_than_or_equal: cutoff]
        ],
        sort: [occurred_on: :desc, inserted_at: :desc],
        load: [:created_by]
      ]
    )
    |> Enum.reduce(%{}, fn activity, acc -> Map.put_new(acc, activity.profile_id, activity) end)
  end
end
