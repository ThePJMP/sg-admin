defmodule SgAdmin.Repo.Migrations.MigrateNotesAndContactsToActivities do
  @moduledoc """
  Data migration for `design_handoff_asistencia/ETAPA_8.md` §5: copies
  `profile_notes` (kind :note) and `attendance_contacts` (kind :call) into
  the new `activities` table, preserving authorship and original timestamps,
  then drops the two superseded tables. Irreversible — the source rows only
  exist inside `activities` after this runs.
  """
  use Ecto.Migration

  def up do
    execute("""
    INSERT INTO activities (id, kind, body, status, inserted_at, updated_at, profile_id, created_by_id)
    SELECT gen_random_uuid(), 'note', body, 'done', inserted_at, updated_at, profile_id, author_profile_id
    FROM profile_notes
    """)

    execute("""
    INSERT INTO activities (id, kind, body, status, inserted_at, updated_at, profile_id, created_by_id)
    SELECT gen_random_uuid(), 'call', note, 'done', contacted_at, contacted_at, profile_id, by_profile_id
    FROM attendance_contacts
    """)

    drop(table(:profile_notes))
    drop(table(:attendance_contacts))
  end

  def down do
    raise Ecto.MigrationError,
      message: "irreversible: profile_notes/attendance_contacts data now lives only in activities"
  end
end
