defmodule SgAdmin.Groups.Checks.ActorIsAdmin do
  @moduledoc """
  Policy bypass check: true when the actor (a `SgAdmin.Accounts.User`) has
  an associated `Profile` with `admin? == true`.
  """
  use Ash.Policy.SimpleCheck

  def describe(_opts), do: "actor's profile is an admin"

  def match?(nil, _context, _opts), do: false

  def match?(actor, _context, _opts) do
    actor
    |> Ash.load!(:profile, authorize?: false)
    |> Map.get(:profile)
    |> case do
      %{admin: true} -> true
      _ -> false
    end
  end
end
