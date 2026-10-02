defmodule SgAdmin.Repo.Migrations.AddFollowUpCases do
  @moduledoc """
  Etapa 10a (`design_handoff_asistencia/ETAPA_10.md` §7): rutas, equipo,
  motivos de cierre y casos de seguimiento. Generada con
  `mix ash_postgres.generate_migrations` y editada a mano para el backfill:

    * cada `Organization` recibe una ruta "Consolidación" que adopta sus
      etapas actuales (antes colgaban de la organización);
    * cada ruta recibe tres motivos de cierre editables;
    * cada `Profile` con `consolidation_stage_id` se vuelve un caso abierto
      (responsable = `follow_up_owner_id`; `opened_at` = su primer
      `stage_change`, o el alta del perfil).

  `profiles.consolidation_stage_id` se conserva, deprecada, y se elimina en
  una migración posterior.
  """

  use Ecto.Migration

  def up do
    alter table(:consolidation_stages) do
      # Nullable hasta el backfill; abajo se vuelve NOT NULL.
      add :track_id, :uuid
    end

    drop_if_exists unique_index(:consolidation_stages, [:organization_id, :name],
                     name: "consolidation_stages_unique_name_per_organization_index"
                   )

    create unique_index(:consolidation_stages, [:track_id, :name],
             name: "consolidation_stages_unique_name_per_track_index",
             where: "(archived_at IS NULL)"
           )

    create table(:closure_reasons, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :name, :text, null: false
      add :outcome, :text, null: false, default: "other"
      add :position, :bigint, null: false, default: 0

      add :inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :archived_at, :utc_datetime_usec
      add :track_id, :uuid, null: false
    end

    create unique_index(:closure_reasons, [:track_id, :name],
             name: "closure_reasons_unique_name_per_track_index",
             where: "(archived_at IS NULL)"
           )

    create table(:follow_up_tracks_versions, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :version_action_type, :text, null: false
      add :version_action_name, :text, null: false
      add :version_source_id, :uuid, null: false
      add :changes, :map

      add :version_inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :version_updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :user_id,
          references(:users,
            column: :id,
            name: "follow_up_tracks_versions_user_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :nothing,
            on_update: :update_all
          )
    end

    create table(:track_team_members_versions, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :version_action_type, :text, null: false
      add :version_action_name, :text, null: false
      add :version_source_id, :uuid, null: false
      add :changes, :map

      add :version_inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :version_updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :user_id,
          references(:users,
            column: :id,
            name: "track_team_members_versions_user_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :nothing,
            on_update: :update_all
          )
    end

    create table(:follow_up_cases_versions, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :version_action_type, :text, null: false
      add :version_action_name, :text, null: false
      add :version_source_id, :uuid, null: false
      add :changes, :map

      add :version_inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :version_updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :user_id,
          references(:users,
            column: :id,
            name: "follow_up_cases_versions_user_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :nothing,
            on_update: :update_all
          )
    end

    create table(:track_team_members, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :role, :text, null: false

      add :inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :track_id, :uuid, null: false
      add :profile_id, :uuid, null: false
    end

    create unique_index(:track_team_members, [:track_id, :profile_id],
             name: "track_team_members_unique_track_profile_index"
           )

    create table(:follow_up_tracks, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
    end

    alter table(:consolidation_stages) do
      modify :track_id,
             references(:follow_up_tracks,
               column: :id,
               name: "consolidation_stages_track_id_fkey",
               type: :uuid,
               prefix: "public"
             )
    end

    alter table(:closure_reasons) do
      modify :track_id,
             references(:follow_up_tracks,
               column: :id,
               name: "closure_reasons_track_id_fkey",
               type: :uuid,
               prefix: "public"
             )
    end

    alter table(:track_team_members) do
      modify :track_id,
             references(:follow_up_tracks,
               column: :id,
               name: "track_team_members_track_id_fkey",
               type: :uuid,
               prefix: "public",
               on_delete: :delete_all
             )

      modify :profile_id,
             references(:profiles,
               column: :id,
               name: "track_team_members_profile_id_fkey",
               type: :uuid,
               prefix: "public",
               on_delete: :delete_all
             )
    end

    alter table(:follow_up_tracks) do
      add :name, :text, null: false
      add :position, :bigint, null: false, default: 0
      add :public_signup_default?, :boolean, null: false, default: false

      add :inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :archived_at, :utc_datetime_usec

      add :organization_id,
          references(:organizations,
            column: :id,
            name: "follow_up_tracks_organization_id_fkey",
            type: :uuid,
            prefix: "public"
          ),
          null: false
    end

    create unique_index(:follow_up_tracks, [:organization_id, :name],
             name: "follow_up_tracks_unique_name_per_organization_index",
             where: "(archived_at IS NULL)"
           )

    create table(:closure_reasons_versions, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :version_action_type, :text, null: false
      add :version_action_name, :text, null: false
      add :version_source_id, :uuid, null: false
      add :changes, :map

      add :version_inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :version_updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :user_id,
          references(:users,
            column: :id,
            name: "closure_reasons_versions_user_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :nothing,
            on_update: :update_all
          )
    end

    create table(:follow_up_cases, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :status, :text, null: false, default: "open"
      add :opened_at, :utc_datetime_usec, null: false
      add :source_note, :text
      add :closure_requested_at, :utc_datetime_usec
      add :closed_at, :utc_datetime_usec
      add :closure_note, :text
      add :closure_snapshot, :map

      add :inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :profile_id,
          references(:profiles,
            column: :id,
            name: "follow_up_cases_profile_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :delete_all
          ),
          null: false

      add :track_id,
          references(:follow_up_tracks,
            column: :id,
            name: "follow_up_cases_track_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :restrict
          ),
          null: false

      add :stage_id,
          references(:consolidation_stages,
            column: :id,
            name: "follow_up_cases_stage_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :restrict
          ),
          null: false

      add :owner_id,
          references(:profiles,
            column: :id,
            name: "follow_up_cases_owner_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :nilify_all
          )

      add :opened_by_id,
          references(:profiles,
            column: :id,
            name: "follow_up_cases_opened_by_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :nilify_all
          )

      add :source_event_id,
          references(:events,
            column: :id,
            name: "follow_up_cases_source_event_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :nilify_all
          )

      add :closure_requested_by_id,
          references(:profiles,
            column: :id,
            name: "follow_up_cases_closure_requested_by_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :nilify_all
          )

      add :closed_by_id,
          references(:profiles,
            column: :id,
            name: "follow_up_cases_closed_by_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :nilify_all
          )

      add :closure_reason_id,
          references(:closure_reasons,
            column: :id,
            name: "follow_up_cases_closure_reason_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :restrict
          )
    end

    create unique_index(:follow_up_cases, [:profile_id, :track_id],
             name: "follow_up_cases_one_open_case_per_profile_track_index",
             where: "(status != 'closed')"
           )

    alter table(:activities) do
      add :follow_up_case_id,
          references(:follow_up_cases,
            column: :id,
            name: "activities_follow_up_case_id_fkey",
            type: :uuid,
            prefix: "public",
            on_delete: :nilify_all
          )
    end

    backfill_tracks_and_cases()

    execute("ALTER TABLE consolidation_stages ALTER COLUMN track_id SET NOT NULL")

    alter table(:consolidation_stages) do
      remove :organization_id
    end
  end

  defp backfill_tracks_and_cases do
    execute("""
    INSERT INTO follow_up_tracks (id, name, position, organization_id, inserted_at, updated_at)
    SELECT gen_random_uuid(), 'Consolidación', 0, id, now(), now() FROM organizations
    """)

    execute("""
    UPDATE consolidation_stages s SET track_id = t.id
    FROM follow_up_tracks t WHERE t.organization_id = s.organization_id
    """)

    execute("""
    INSERT INTO closure_reasons (id, name, outcome, position, track_id, inserted_at, updated_at)
    SELECT gen_random_uuid(), r.name, r.outcome, r.position, t.id, now(), now()
    FROM follow_up_tracks t
    CROSS JOIN (VALUES ('Integrado', 'success', 0), ('Sin respuesta', 'lost', 1), ('Otro', 'other', 2))
      AS r(name, outcome, position)
    """)

    execute("""
    INSERT INTO follow_up_cases
      (id, status, opened_at, profile_id, track_id, stage_id, owner_id, inserted_at, updated_at)
    SELECT gen_random_uuid(), 'open',
      COALESCE(
        (SELECT min(a.inserted_at) FROM activities a
          WHERE a.profile_id = p.id AND a.kind = 'stage_change'),
        p.inserted_at),
      p.id, s.track_id, s.id, p.follow_up_owner_id, now(), now()
    FROM profiles p
    JOIN consolidation_stages s ON s.id = p.consolidation_stage_id
    WHERE p.archived_at IS NULL
    """)
  end

  def down do
    alter table(:consolidation_stages) do
      add :organization_id,
          references(:organizations,
            column: :id,
            name: "consolidation_stages_organization_id_fkey",
            type: :uuid,
            prefix: "public"
          )
    end

    execute("""
    UPDATE consolidation_stages s SET organization_id = t.organization_id
    FROM follow_up_tracks t WHERE t.id = s.track_id
    """)

    drop constraint(:activities, "activities_follow_up_case_id_fkey")

    alter table(:activities) do
      remove :follow_up_case_id
    end

    drop constraint(:follow_up_cases, "follow_up_cases_profile_id_fkey")

    drop constraint(:follow_up_cases, "follow_up_cases_track_id_fkey")

    drop constraint(:follow_up_cases, "follow_up_cases_stage_id_fkey")

    drop constraint(:follow_up_cases, "follow_up_cases_owner_id_fkey")

    drop constraint(:follow_up_cases, "follow_up_cases_opened_by_id_fkey")

    drop constraint(:follow_up_cases, "follow_up_cases_source_event_id_fkey")

    drop constraint(:follow_up_cases, "follow_up_cases_closure_requested_by_id_fkey")

    drop constraint(:follow_up_cases, "follow_up_cases_closed_by_id_fkey")

    drop constraint(:follow_up_cases, "follow_up_cases_closure_reason_id_fkey")

    drop_if_exists unique_index(:follow_up_cases, [:profile_id, :track_id],
                     name: "follow_up_cases_one_open_case_per_profile_track_index"
                   )

    drop table(:follow_up_cases)

    drop constraint(:closure_reasons_versions, "closure_reasons_versions_user_id_fkey")

    drop table(:closure_reasons_versions)

    drop constraint(:follow_up_tracks, "follow_up_tracks_organization_id_fkey")

    drop_if_exists unique_index(:follow_up_tracks, [:organization_id, :name],
                     name: "follow_up_tracks_unique_name_per_organization_index"
                   )

    alter table(:follow_up_tracks) do
      remove :organization_id
      remove :archived_at
      remove :updated_at
      remove :inserted_at
      remove :public_signup_default?
      remove :position
      remove :name
    end

    drop constraint(:track_team_members, "track_team_members_track_id_fkey")

    drop constraint(:track_team_members, "track_team_members_profile_id_fkey")

    alter table(:track_team_members) do
      modify :profile_id, :uuid
      modify :track_id, :uuid
    end

    drop constraint(:closure_reasons, "closure_reasons_track_id_fkey")

    alter table(:closure_reasons) do
      modify :track_id, :uuid
    end

    drop constraint(:consolidation_stages, "consolidation_stages_track_id_fkey")

    alter table(:consolidation_stages) do
      modify :track_id, :uuid, null: true
    end

    drop table(:follow_up_tracks)

    drop_if_exists unique_index(:track_team_members, [:track_id, :profile_id],
                     name: "track_team_members_unique_track_profile_index"
                   )

    drop table(:track_team_members)

    drop constraint(:follow_up_cases_versions, "follow_up_cases_versions_user_id_fkey")

    drop table(:follow_up_cases_versions)

    drop constraint(:track_team_members_versions, "track_team_members_versions_user_id_fkey")

    drop table(:track_team_members_versions)

    drop constraint(:follow_up_tracks_versions, "follow_up_tracks_versions_user_id_fkey")

    drop table(:follow_up_tracks_versions)

    drop_if_exists unique_index(:closure_reasons, [:track_id, :name],
                     name: "closure_reasons_unique_name_per_track_index"
                   )

    drop table(:closure_reasons)

    drop_if_exists unique_index(:consolidation_stages, [:track_id, :name],
                     name: "consolidation_stages_unique_name_per_track_index"
                   )

    create unique_index(:consolidation_stages, [:organization_id, :name],
             name: "consolidation_stages_unique_name_per_organization_index",
             where: "(archived_at IS NULL)"
           )

    alter table(:consolidation_stages) do
      remove :track_id
    end
  end
end
