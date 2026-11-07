defmodule SgAdmin.Repo.Migrations.GroupToActivity do
  @moduledoc """
  Rename Group → Activity and add type field.
  - Rename groups table to activities
  - Add type column with default 'small_group'
  - Update all FKs: group_id → activity_id in meetings, group_leaders, and members tables
  - Update Zone relationship: groups → activities
  """

  use Ecto.Migration

  def up do
    # Add type column to groups table before renaming (we'll migrate it with the rename)
    alter table(:groups) do
      add :type, :text, null: false, default: "small_group"
    end

    # Rename groups table to activities
    execute("ALTER TABLE groups RENAME TO activities")

    # Rename the FK constraint and primary key constraint
    execute("ALTER TABLE activities RENAME CONSTRAINT groups_pkey TO activities_pkey")

    execute(
      "ALTER TABLE activities RENAME CONSTRAINT groups_zone_id_fkey TO activities_zone_id_fkey"
    )

    # Rename group_id to activity_id in meetings table
    execute("ALTER TABLE meetings RENAME COLUMN group_id TO activity_id")

    execute(
      "ALTER TABLE meetings RENAME CONSTRAINT meetings_group_id_fkey TO meetings_activity_id_fkey"
    )

    # Rename group_id to activity_id in members table (need to recreate FK since column rename doesn't auto-rename constraint)
    execute("ALTER TABLE members DROP CONSTRAINT members_group_id_fkey")
    execute("ALTER TABLE members RENAME COLUMN group_id TO activity_id")

    execute(
      "ALTER TABLE members ADD CONSTRAINT members_activity_id_fkey FOREIGN KEY (activity_id) REFERENCES activities(id)"
    )

    # Rename group_id to activity_id in group_leaders table
    execute("ALTER TABLE group_leaders RENAME COLUMN group_id TO activity_id")

    execute(
      "ALTER TABLE group_leaders RENAME CONSTRAINT group_leaders_group_id_fkey TO group_leaders_activity_id_fkey"
    )

    # Update the unique index on meetings
    execute(
      "ALTER INDEX meetings_unique_group_week_index RENAME TO meetings_unique_activity_week_index"
    )

    # Update the unique index on group_leaders
    execute(
      "ALTER INDEX group_leaders_unique_profile_group_index RENAME TO group_leaders_unique_profile_activity_index"
    )
  end

  def down do
    # Reverse the index renames
    execute(
      "ALTER INDEX group_leaders_unique_profile_activity_index RENAME TO group_leaders_unique_profile_group_index"
    )

    execute(
      "ALTER INDEX meetings_unique_activity_week_index RENAME TO meetings_unique_group_week_index"
    )

    # Reverse the group_leaders FK changes
    execute(
      "ALTER TABLE group_leaders RENAME CONSTRAINT group_leaders_activity_id_fkey TO group_leaders_group_id_fkey"
    )

    execute("ALTER TABLE group_leaders RENAME COLUMN activity_id TO group_id")

    # Reverse the meetings FK changes
    execute(
      "ALTER TABLE meetings RENAME CONSTRAINT meetings_activity_id_fkey TO meetings_group_id_fkey"
    )

    execute("ALTER TABLE meetings RENAME COLUMN activity_id TO group_id")

    # Reverse the table and constraint renames BEFORE fixing members FK (so groups table exists)
    execute(
      "ALTER TABLE activities RENAME CONSTRAINT activities_zone_id_fkey TO groups_zone_id_fkey"
    )

    execute("ALTER TABLE activities RENAME CONSTRAINT activities_pkey TO groups_pkey")
    execute("ALTER TABLE activities RENAME TO groups")

    # Reverse the members FK changes (need to recreate since column rename doesn't auto-rename)
    execute("ALTER TABLE members DROP CONSTRAINT members_activity_id_fkey")
    execute("ALTER TABLE members RENAME COLUMN activity_id TO group_id")

    execute(
      "ALTER TABLE members ADD CONSTRAINT members_group_id_fkey FOREIGN KEY (group_id) REFERENCES groups(id)"
    )

    # Remove the type column
    alter table(:groups) do
      remove :type
    end
  end
end
