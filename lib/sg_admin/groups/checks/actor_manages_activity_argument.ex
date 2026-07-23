defmodule SgAdmin.Groups.Checks.ActorManagesActivityArgument do
  @moduledoc """
  Simple check for generic actions (e.g. `Meeting.get_or_create_current`)
  that take an `activity_id` argument but have no record/changeset for
  `ActorManagesVia` to filter on. True when the actor's `Profile` leads the
  referenced activity or one of its ancestor zones/networks.
  """
  use Ash.Policy.SimpleCheck
  require Ash.Query

  def describe(_opts), do: "actor's profile is a leader of the referenced activity's hierarchy"

  def match?(actor, %{subject: subject}, _opts) do
    with activity_id when not is_nil(activity_id) <- Ash.ActionInput.get_argument(subject, :activity_id),
         profile_id when not is_nil(profile_id) <- SgAdmin.Groups.Checks.ActorProfile.id(actor) do
      SgAdmin.Groups.Activity
      |> Ash.Query.filter(id == ^activity_id)
      |> Ash.Query.filter(
        exists([:leaders], id == ^profile_id) or
          exists([:zone, :leaders], id == ^profile_id) or
          exists([:zone, :network, :leaders], id == ^profile_id)
      )
      |> Ash.exists?(authorize?: false)
    else
      _ -> false
    end
  end
end
