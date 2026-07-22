defmodule SgAdmin.Groups.Checks.ActorManagesGroupArgument do
  @moduledoc """
  Simple check for generic actions (e.g. `Meeting.get_or_create_current`)
  that take a `group_id` argument but have no record/changeset for
  `ActorManagesVia` to filter on. True when the actor's `Profile` leads the
  referenced group or one of its ancestor zones/networks.
  """
  use Ash.Policy.SimpleCheck
  require Ash.Query

  def describe(_opts), do: "actor's profile is a leader of the referenced group's hierarchy"

  def match?(actor, %{subject: subject}, _opts) do
    with group_id when not is_nil(group_id) <- Ash.ActionInput.get_argument(subject, :group_id),
         profile_id when not is_nil(profile_id) <- SgAdmin.Groups.Checks.ActorProfile.id(actor) do
      SgAdmin.Groups.Group
      |> Ash.Query.filter(id == ^group_id)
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
