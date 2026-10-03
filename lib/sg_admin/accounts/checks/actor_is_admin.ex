defmodule SgAdmin.Accounts.Checks.ActorIsAdmin do
  @moduledoc """
  Policy bypass check: true when the actor (a `SgAdmin.Accounts.User`) has
  `admin == true`. Administration authority is a property of the credential,
  not the person (`design_handoff_admin` §4), so this never needs a linked
  `Profile` — a technical administrator who doesn't congregate can still
  administer.
  """
  use Ash.Policy.SimpleCheck

  def describe(_opts), do: "actor is a system administrator"

  def match?(%{admin: true}, _context, _opts), do: true
  def match?(_actor, _context, _opts), do: false
end
