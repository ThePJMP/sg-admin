defmodule SgAdmin.Groups.Changes.ClearResponsibleForMembers do
  @moduledoc """
  `Membership.responsible?` marks a group's point person, which only makes
  sense for a leader. Demoting someone to `:member` clears it, so promoting
  them again later doesn't silently bring the flag back.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    if Ash.Changeset.get_attribute(changeset, :role) == :member do
      Ash.Changeset.force_change_attribute(changeset, :responsible?, false)
    else
      changeset
    end
  end
end
