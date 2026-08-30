defmodule SgAdmin.Accounts.Changes.ComposeFullName do
  @moduledoc """
  Keeps `:name` in sync as an auto-generated display name — "First Paternal
  Maternal" — since `:name` is no longer directly settable and the app still
  has many read-only call sites (reports, rosters, dashboards) that just
  read `.name` for display instead of the three split name attributes.
  """
  use Ash.Resource.Change

  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      name =
        [:first_name, :paternal_last_name, :maternal_last_name]
        |> Enum.map(&Ash.Changeset.get_attribute(changeset, &1))
        |> Enum.reject(&(&1 in [nil, ""]))
        |> Enum.join(" ")

      Ash.Changeset.force_change_attribute(changeset, :name, name)
    end)
  end
end
