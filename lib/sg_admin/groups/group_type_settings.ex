defmodule SgAdmin.Groups.GroupTypeSettings do
  @moduledoc """
  Embedded settings for a `GroupType`, stored as a single JSONB column.
  Add new settings here without requiring additional migrations.

  - `shows_nested_members?` — when true, the group's member list includes
    members from all descendant subgroups recursively, not just direct members.
    Useful for container types like Red or Zona where members live in subgroups.

  - `allow_direct_members?` — when false, the "Agregar miembro" button and
    the members section are hidden. Useful for pure container types that manage
    people exclusively through subgroups.
  """
  use Ash.Resource, data_layer: :embedded

  attributes do
    attribute :shows_nested_members?, :boolean do
      default false
      public? true
    end

    attribute :allow_direct_members?, :boolean do
      default true
      public? true
    end
  end
end
