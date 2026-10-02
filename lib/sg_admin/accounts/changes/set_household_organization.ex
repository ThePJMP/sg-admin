defmodule SgAdmin.Accounts.Changes.SetHouseholdOrganization do
  @moduledoc """
  Backs `Household.create` — `organization_id` isn't user-supplied (there's
  no per-household org picker in the UI); this pilot runs under a single
  `Organization`, same assumption `Groups.current_organization!/1` makes
  elsewhere.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    organization = SgAdmin.Groups.current_organization!(authorize?: false)
    Ash.Changeset.force_change_attribute(changeset, :organization_id, organization.id)
  end
end
