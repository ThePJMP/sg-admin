defmodule SgAdmin.Groups.Validations.GroupTypeAllowedUnderParent do
  @moduledoc """
  A `Group` with no `parent_id` (a root-level `Group`, directly under the
  `Organization`) is only valid if its `group_type` has `allow_root?: true`.

  A `Group` with a `parent_id` is only valid if a `GroupTypeNesting` row
  exists allowing the parent's `group_type_id` to have children of this
  group's `group_type_id` — including the parent and child type being the
  same row (self-nesting), when an admin has configured that.
  """
  use Ash.Resource.Validation

  alias SgAdmin.Groups.{Group, GroupType, GroupTypeNesting}

  @impl true
  def atomic(_changeset, _opts, _context) do
    {:not_atomic, "requires reading the parent group's type from the database"}
  end

  @impl true
  def validate(changeset, _opts, _context) do
    parent_id = Ash.Changeset.get_attribute(changeset, :parent_id)
    group_type_id = Ash.Changeset.get_attribute(changeset, :group_type_id)

    case parent_id do
      nil ->
        validate_root(group_type_id)

      parent_id ->
        parent = Ash.get!(Group, parent_id, authorize?: false)
        validate_nesting(parent.group_type_id, group_type_id)
    end
  end

  defp validate_root(nil), do: :ok

  defp validate_root(group_type_id) do
    case Ash.get!(GroupType, group_type_id, authorize?: false) do
      %GroupType{allow_root?: true} ->
        :ok

      %GroupType{} ->
        {:error,
         field: :group_type_id,
         message: "no está permitido como tipo de grupo raíz en esta organización"}
    end
  end

  defp validate_nesting(nil, _child_type_id), do: :ok
  defp validate_nesting(_parent_type_id, nil), do: :ok

  defp validate_nesting(parent_type_id, child_type_id) do
    GroupTypeNesting
    |> Ash.Query.filter(parent_type_id == ^parent_type_id and child_type_id == ^child_type_id)
    |> Ash.exists?(authorize?: false)
    |> case do
      true ->
        :ok

      false ->
        {:error,
         field: :group_type_id,
         message: "no está permitido como hijo de este tipo de grupo padre"}
    end
  end
end
