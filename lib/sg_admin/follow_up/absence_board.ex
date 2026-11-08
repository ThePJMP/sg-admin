defmodule SgAdmin.FollowUp.AbsenceBoard do
  @moduledoc """
  One read-model for «who is absent and who is looking after them»: joins the
  attendance engine (`AttendanceAlerts`) with open absence cases, recent
  contacts and owners, so Alertas, the nav badge and Hoy classify and count
  the same way instead of each re-deriving it.

  Every person in `alerts` or `followups` gets exactly one `state`:

    * `:in_case` — an open absence case exists; the case is the place to act.
    * `:contacted` — an alert row already reached inside the alert window.
    * `:needs_contact` — an alert row nobody has reached nor opened a case for.
    * `:leader_logging` — long absence the leader already records with a reason.

  `no_data` is not a state (it is the leader's chore, not the person's); it is
  only counted. "Contacted" has one definition (`RecentContacts`, the alert
  window) for both lists.
  """
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.RecentContacts
  alias SgAdmin.Groups.AttendanceAlerts

  @doc """
  Builds the board for the already-authorized `group_ids`. With a `nil` actor
  (the nav badge, which only has a profile id) cases are read unauthorized —
  still scoped by `group_ids`, and only counted.
  """
  def build(group_ids, actor),
    do: group_ids |> AttendanceAlerts.for_groups() |> from_engine(actor)

  @doc "Like `build/2`, for a caller that already ran `AttendanceAlerts.for_groups/1`."
  def from_engine(engine, actor) do
    ids = Enum.uniq(Enum.map(engine.alerts ++ engine.followups, & &1.profile.id))

    {track, cases} = open_cases(ids, actor)

    engine
    |> classify(
      cases,
      RecentContacts.by_profile(ids, engine.settings.window_weeks),
      profile_owners(ids)
    )
    |> Map.put(:track, track)
  end

  @doc """
  Pure classification. `cases`, `contacted` and `owners` are maps keyed by
  profile id; `owner` on each row is the case owner, else the profile's.
  """
  def classify(engine, cases, contacted, owners) do
    alerts =
      Enum.map(engine.alerts, fn row ->
        row
        |> decorate(cases, contacted, owners)
        |> Map.put(:state, alert_state(row, cases, contacted))
      end)

    followups =
      engine.followups
      |> Enum.reject(
        &(Map.has_key?(contacted, &1.profile.id) and not Map.has_key?(cases, &1.profile.id))
      )
      |> Enum.map(fn row ->
        state = if Map.has_key?(cases, row.profile.id), do: :in_case, else: :leader_logging
        row |> decorate(cases, contacted, owners) |> Map.put(:state, state)
      end)

    rows = alerts ++ followups
    count = fn state -> Enum.count(rows, &(&1.state == state)) end

    %{
      rows: rows,
      engine: engine,
      counts: %{
        needs_contact: count.(:needs_contact),
        in_case: count.(:in_case),
        contacted: count.(:contacted),
        leader_logging: count.(:leader_logging),
        no_data: engine.no_data |> Enum.map(& &1.profile.id) |> Enum.uniq() |> length()
      }
    }
  end

  defp alert_state(row, cases, contacted) do
    cond do
      Map.has_key?(cases, row.profile.id) -> :in_case
      contact_still_valid?(row, contacted) -> :contacted
      true -> :needs_contact
    end
  end

  # A contact only silences the alert until the person misses again after it.
  defp contact_still_valid?(row, contacted) do
    case {Map.get(contacted, row.profile.id), Map.get(row, :last_absence_on)} do
      {nil, _} -> false
      {_contact, nil} -> true
      {contact, last_absence} -> Date.compare(contact.occurred_on, last_absence) != :lt
    end
  end

  defp decorate(row, cases, contacted, owners) do
    case_ = Map.get(cases, row.profile.id)

    Map.merge(row, %{
      case: case_,
      last_contact: Map.get(contacted, row.profile.id),
      owner: (case_ && case_.owner) || Map.get(owners, row.profile.id)
    })
  end

  # {track «Abrir seguimiento» opens cases in, profile_id => open case there}
  defp open_cases(ids, actor) do
    opts = if actor, do: [actor: actor], else: [authorize?: false]
    track = Enum.find(FollowUp.list_follow_up_tracks!(opts), & &1.absence_followup?)

    cases =
      if track && ids != [] do
        FollowUp.list_open_follow_up_cases!(
          opts ++
            [query: [filter: [track_id: track.id, profile_id: [in: ids]]], load: [:stage, :owner]]
        )
        |> Map.new(&{&1.profile_id, &1})
      else
        %{}
      end

    {track, cases}
  end

  defp profile_owners([]), do: %{}

  defp profile_owners(ids) do
    SgAdmin.Accounts.list_profiles!(
      authorize?: false,
      query: [filter: [id: [in: ids]]],
      load: [:follow_up_owner]
    )
    |> Map.new(&{&1.id, &1.follow_up_owner})
  end
end
