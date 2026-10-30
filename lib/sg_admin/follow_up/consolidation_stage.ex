defmodule SgAdmin.FollowUp.ConsolidationStage do
  @moduledoc """
  Una etapa del embudo de consolidación (`design_handoff_asistencia`
  ETAPA_9.md §3/9a), configurable por `Organization` — nada de nombres de
  etapa hardcodeados. Las columnas de `ConsolidationLive` son las etapas no
  archivadas, ordenadas por `position`.

  Desde la Etapa 10 las etapas cuelgan de una `FollowUpTrack` y quien está
  en una etapa es un `FollowUpCase` abierto (ya no el `Profile`). Archivar
  una etapa la saca del tablero; los casos que estaban en ella conservan el
  vínculo y la siguen mostrando hasta que alguien los mueva.

  `position` no lleva identity única: reordenar intercambia posiciones de a
  dos filas y una restricción única obligaría a un valor temporal. El orden
  en lectura desempata por `inserted_at`.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.FollowUp,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshArchival.Resource, AshPaperTrail.Resource]

  postgres do
    table "consolidation_stages"
    repo SgAdmin.Repo

    identity_wheres_to_sql unique_name_per_track: "archived_at IS NULL"
  end

  # Soft-archive instead of destroy (design_handoff_admin/PLAN.md Etapa 2).
  archive do
    exclude_read_actions [:all_including_archived, :archived]
    exclude_destroy_actions [:delete_permanently]
  end

  # Registro de auditoría (design_handoff_admin §8, PLAN.md Etapa 9).
  paper_trail do
    change_tracking_mode :changes_only
    store_action_name? true
    ignore_attributes [:inserted_at, :updated_at]
    reference_source? false
    belongs_to_actor :user, SgAdmin.Accounts.User, domain: SgAdmin.Accounts
  end

  actions do
    defaults [:read, :destroy, update: [:name, :position, :requires_report?, :sla_days]]

    read :ordered do
      description "Active stages of every track in funnel order."
      prepare build(sort: [position: :asc, inserted_at: :asc])
    end

    read :for_track do
      description "Active stages of one track in funnel order — the board's columns."
      argument :track_id, :uuid, allow_nil?: false
      filter expr(track_id == ^arg(:track_id))
      prepare build(sort: [position: :asc, inserted_at: :asc])
    end

    create :create do
      description "Agrega la etapa al final del embudo de su ruta (position = última + 1)."
      accept [:name, :track_id]
      change SgAdmin.FollowUp.Changes.AppendConsolidationStagePosition
    end

    read :all_including_archived do
      description "Both active and archived rows — for the admin \"Todas\" view."
      prepare build(sort: [position: :asc, inserted_at: :asc])
    end

    read :archived do
      filter expr(not is_nil(archived_at))
    end

    update :unarchive do
      change set_attribute(:archived_at, nil)
      atomic_upgrade_with :archived
    end

    destroy :delete_permanently do
      description "Hard delete, bypassing archival."
    end
  end

  policies do
    bypass SgAdmin.Accounts.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if SgAdmin.Accounts.Checks.ActorIsAdmin
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :name, :string do
      allow_nil? false
      public? true
    end

    attribute :position, :integer do
      allow_nil? false
      default 0
      public? true
    end

    attribute :sla_days, :integer do
      description "Días que un caso puede estar en esta etapa; pasado el plazo se marca envejecido. Nulo = sin plazo."
      public? true
      constraints min: 1
    end

    attribute :requires_report?, :boolean do
      description "Falso en las etapas en que basta una actualización de progreso, sin reporte periódico."
      allow_nil? false
      default true
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :track, SgAdmin.FollowUp.FollowUpTrack do
      allow_nil? false
    end

    has_many :cases, SgAdmin.FollowUp.FollowUpCase do
      destination_attribute :stage_id
    end
  end

  aggregates do
    # "Personas" en /admin/consolidation: cuántos casos abiertos están hoy en esta etapa.
    count :profiles_count, :cases do
      filter expr(status != :closed)
    end
  end

  identities do
    identity :unique_name_per_track, [:track_id, :name], where: expr(is_nil(archived_at))
  end
end
