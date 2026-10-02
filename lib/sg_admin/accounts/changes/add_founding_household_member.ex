defmodule SgAdmin.Accounts.Changes.AddFoundingHouseholdMember do
  @moduledoc """
  Backs `Household.create` — once the household exists, attaches the
  founding `profile_id` argument to it via `Profile.join_household`.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, context) do
    Ash.Changeset.after_action(changeset, fn changeset, household ->
      profile_id = Ash.Changeset.get_argument(changeset, :profile_id)

      SgAdmin.Accounts.Profile
      |> Ash.get!(profile_id, authorize?: false)
      |> Ash.Changeset.for_update(:join_household, %{household_id: household.id},
        actor: context.actor,
        authorize?: false
      )
      |> Ash.update!()

      {:ok, household}
    end)
  end
end
