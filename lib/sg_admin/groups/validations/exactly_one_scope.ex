defmodule SgAdmin.Groups.Validations.ExactlyOneScope do
  @moduledoc """
  Requires exactly one of `group_id` / `organization_id` to be set — a
  resource is either scoped to one organizing `Group` (the original
  behavior) or directly to an `Organization` (rolling up attendance across
  every root `Group` in it), never both and never neither. Used by
  `SgAdmin.Groups.Event` and `SgAdmin.Groups.Meeting`.
  """
  use Ash.Resource.Validation

  @impl true
  def atomic(_changeset, _opts, _context) do
    {:not_atomic, "requires reading unmodified attributes off the changeset data"}
  end

  @impl true
  def validate(changeset, _opts, _context) do
    group_id =
      Ash.Changeset.get_attribute(changeset, :group_id) ||
        Ash.Changeset.get_data(changeset, :group_id)

    organization_id =
      Ash.Changeset.get_attribute(changeset, :organization_id) ||
        Ash.Changeset.get_data(changeset, :organization_id)

    case {group_id, organization_id} do
      {nil, nil} ->
        {:error, field: :group_id, message: "debe pertenecer a un grupo o a la organización"}

      {group_id, organization_id} when not is_nil(group_id) and not is_nil(organization_id) ->
        {:error,
         field: :group_id,
         message: "no puede pertenecer a un grupo y a la organización a la vez"}

      _ ->
        :ok
    end
  end
end
