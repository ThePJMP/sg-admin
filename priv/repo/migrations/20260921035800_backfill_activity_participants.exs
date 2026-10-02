defmodule SgAdmin.Repo.Migrations.BackfillActivityParticipants do
  @moduledoc """
  Data migration for `design_handoff_seguimiento_pastoral/README.md` Parte
  1: every `Activity` that already exists gets an `activity_participants`
  row for its own `created_by_id`, so past history doesn't look
  participant-less once the UI starts reading `participants` instead of
  `created_by`.
  """
  use Ecto.Migration

  def up do
    execute("""
    INSERT INTO activity_participants (id, activity_id, profile_id, inserted_at, updated_at)
    SELECT gen_random_uuid(), id, created_by_id, inserted_at, updated_at
    FROM activities
    WHERE created_by_id IS NOT NULL
    """)
  end

  def down do
    execute("""
    DELETE FROM activity_participants
    WHERE activity_id IN (SELECT id FROM activities WHERE created_by_id IS NOT NULL)
    AND profile_id IN (SELECT created_by_id FROM activities WHERE created_by_id IS NOT NULL)
    """)
  end
end
