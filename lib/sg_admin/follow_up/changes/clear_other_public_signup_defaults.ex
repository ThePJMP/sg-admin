defmodule SgAdmin.FollowUp.Changes.ClearOtherPublicSignupDefaults do
  @moduledoc """
  Backs `FollowUpTrack.set_public_signup_default` — at most one track per
  organization is the public-signup destination, so marking this one clears
  the flag on its siblings.
  """
  use Ash.Resource.Change
  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, track ->
      SgAdmin.FollowUp.FollowUpTrack
      |> Ash.Query.filter(
        organization_id == ^track.organization_id and id != ^track.id and
          public_signup_default? == true
      )
      |> Ash.read!(authorize?: false)
      |> Enum.each(&SgAdmin.FollowUp.clear_public_signup_default!(&1, authorize?: false))

      {:ok, track}
    end)
  end
end
