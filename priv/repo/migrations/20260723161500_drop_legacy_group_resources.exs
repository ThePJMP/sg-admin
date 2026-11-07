defmodule SgAdmin.Repo.Migrations.DropLegacyGroupResources do
  @moduledoc """
  Drops the legacy Network/Zone/Activity/NetworkLeader/ZoneLeader tables,
  superseded by the self-referencing `groups` table added in
  `unify_group_hierarchy`. Dev/prototype DB only, no data to preserve.
  """

  use Ecto.Migration

  def up do
    drop_if_exists table(:zone_leaders)
    drop_if_exists table(:network_leaders)
    drop_if_exists table(:activities)
    drop_if_exists table(:zones)
    drop_if_exists table(:networks)
  end

  def down do
    create table(:networks, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :name, :text, null: false

      add :inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")
    end

    create table(:zones, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :name, :text, null: false

      add :inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :network_id,
          references(:networks,
            column: :id,
            name: "zones_network_id_fkey",
            type: :uuid,
            prefix: "public"
          ),
          null: false
    end

    create table(:activities, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true
      add :name, :text, null: false
      add :type, :text, null: false, default: "small_group"

      add :inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :zone_id,
          references(:zones,
            column: :id,
            name: "activities_zone_id_fkey",
            type: :uuid,
            prefix: "public"
          ),
          null: false
    end

    create table(:network_leaders, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true

      add :inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :network_id,
          references(:networks,
            column: :id,
            name: "network_leaders_network_id_fkey",
            type: :uuid,
            prefix: "public"
          ),
          null: false

      add :profile_id,
          references(:profiles,
            column: :id,
            name: "network_leaders_profile_id_fkey",
            type: :uuid,
            prefix: "public"
          ),
          null: false
    end

    create table(:zone_leaders, primary_key: false) do
      add :id, :uuid, null: false, default: fragment("gen_random_uuid()"), primary_key: true

      add :inserted_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :updated_at, :utc_datetime_usec,
        null: false,
        default: fragment("(now() AT TIME ZONE 'utc')")

      add :zone_id,
          references(:zones,
            column: :id,
            name: "zone_leaders_zone_id_fkey",
            type: :uuid,
            prefix: "public"
          ),
          null: false

      add :profile_id,
          references(:profiles,
            column: :id,
            name: "zone_leaders_profile_id_fkey",
            type: :uuid,
            prefix: "public"
          ),
          null: false
    end
  end
end
