defmodule SgAdmin.Accounts.Checks.ActorProfile do
  @moduledoc """
  Shared helper for policy checks: resolves the `Profile` id belonging to
  the actor (a `SgAdmin.Accounts.User`), or `nil` if there is no actor or
  no associated profile.
  """

  def id(nil), do: nil

  def id(actor) do
    actor
    |> Ash.load!(:profile, authorize?: false)
    |> Map.get(:profile)
    |> case do
      %{id: id} -> id
      _ -> nil
    end
  end
end
