defmodule SgAdmin.Accounts.Changes.SendTaskDigestEmail do
  @moduledoc """
  Backs `Profile.send_task_digest` — the AshOban trigger's per-profile action.
  After the (empty) update it hands the profile to `SgAdmin.FollowUp.TaskDigest`,
  which decides whether there is anything to send.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, profile ->
      SgAdmin.FollowUp.TaskDigest.deliver(profile)
      {:ok, profile}
    end)
  end
end
