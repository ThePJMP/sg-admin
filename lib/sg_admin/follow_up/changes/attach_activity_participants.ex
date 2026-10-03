defmodule SgAdmin.FollowUp.Changes.AttachActivityParticipants do
  @moduledoc """
  Backs `Activity.log`/`add_task`
  (Etapa 9c, participantes múltiples (commit fee688b)): creates the
  `ActivityParticipant` rows from the `participant_ids` argument once the
  activity itself exists. An empty/absent argument defaults to just the
  actor's own profile — same credit `StampActivityAuthor` gives as author,
  since most contacts are logged by the person who made them.
  """
  use Ash.Resource.Change

  alias SgAdmin.FollowUp.ActivityParticipant
  alias SgAdmin.Accounts.Checks.ActorProfile

  @impl true
  def change(changeset, _opts, context) do
    actor = context.actor
    actor_profile_id = ActorProfile.id(actor)

    Ash.Changeset.after_action(changeset, fn changeset, activity ->
      participant_ids =
        case Ash.Changeset.get_argument(changeset, :participant_ids) do
          ids when is_list(ids) and ids != [] -> Enum.uniq(ids)
          _ -> List.wrap(actor_profile_id)
        end

      Enum.each(participant_ids, fn profile_id ->
        ActivityParticipant
        |> Ash.Changeset.for_create(
          :create,
          %{activity_id: activity.id, profile_id: profile_id},
          authorize?: false
        )
        |> Ash.create!()
      end)

      {:ok, activity}
    end)
  end
end
