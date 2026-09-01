defmodule SgAdmin.Accounts.Changes.SetLinkedUserSuspended do
  @moduledoc """
  Persona ↔ Usuario, §4 / `design_handoff_admin/PLAN.md` Etapa 2c: a person
  and their login credential are two different things, but archiving the
  person must not leave an orphaned, still-usable credential pointing at a
  ficha nobody sees anymore.

  Used on `Profile`'s `:destroy` (archive) and `:unarchive` actions with
  `suspended?: true` / `false`. When the profile has no linked `User` it's a
  no-op. Setting `true` also revokes every outstanding token
  (`log_out_everywhere`) so an already-open session dies immediately, not
  just on the credential's next sign-in attempt.

  Runs with `authorize?: false`: this is an internal consequence of the
  archive/unarchive the caller was already authorized to do, not a new
  permission to check — an actor who can archive a leader's profile isn't
  necessarily one who could edit that leader's `User` directly.
  """
  use Ash.Resource.Change

  alias SgAdmin.Accounts

  @impl true
  def change(changeset, opts, _context) do
    suspended? = Keyword.fetch!(opts, :suspended?)

    Ash.Changeset.after_action(changeset, fn _changeset, profile ->
      with user_id when not is_nil(user_id) <- profile.user_id,
           {:ok, user} <- Ash.get(SgAdmin.Accounts.User, user_id, authorize?: false) do
        Accounts.set_user_suspended!(user, %{suspended?: suspended?}, authorize?: false)

        if suspended? do
          Accounts.log_out_user_everywhere!(user, authorize?: false)
        end
      end

      {:ok, profile}
    end)
  end
end
