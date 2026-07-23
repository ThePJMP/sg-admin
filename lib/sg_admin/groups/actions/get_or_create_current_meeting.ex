defmodule SgAdmin.Groups.Actions.GetOrCreateCurrentMeeting do
  @moduledoc """
  Implementation for `SgAdmin.Groups.Meeting.get_or_create_current`: finds
  the `Meeting` for the current ISO calendar week (Monday-Sunday) for the
  given activity, creating it if it doesn't exist yet.
  """
  use Ash.Resource.Actions.Implementation
  require Ash.Query

  @impl true
  def run(input, _opts, context) do
    activity_id = Ash.ActionInput.get_argument(input, :activity_id)
    week_date = Date.beginning_of_week(Date.utc_today())

    SgAdmin.Groups.Meeting
    |> Ash.Query.filter(activity_id == ^activity_id and week_date == ^week_date)
    |> Ash.read_one(actor: context.actor, authorize?: context.authorize?)
    |> case do
      {:ok, nil} ->
        SgAdmin.Groups.Meeting
        |> Ash.Changeset.for_create(:create, %{activity_id: activity_id, week_date: week_date},
          actor: context.actor,
          authorize?: context.authorize?
        )
        |> Ash.create()

      {:ok, meeting} ->
        {:ok, meeting}

      {:error, error} ->
        {:error, error}
    end
  end
end
