defmodule SgAdmin.Groups.ConsolidationStage do
  @moduledoc """
  Una etapa del embudo de consolidación (`design_handoff_asistencia`
  ETAPA_9.md §3/9a), configurable por `Organization` — nada de nombres de
  etapa hardcodeados. Las columnas de `ConsolidacionLive` son las etapas no
  archivadas, ordenadas por `position`.

  Un `Profile` está en el embudo cuando tiene `consolidation_stage_id`; nil
  = fuera del embudo (opt-in por persona). Archivar una etapa la saca del
  tablero; las personas que estaban en ella conservan el vínculo y siguen
  mostrándolo en su perfil hasta que alguien las mueva.

  `position` no lleva identity única: reordenar intercambia posiciones de a
  dos filas y una restricción única obligaría a un valor temporal. El orden
  en lectura desempata por `inserted_at`.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshArchival.Resource, AshPaperTrail.Resource]

  postgres do
    table "consolidation_stages"
    repo SgAdmin.Repo

    identity_wheres_to_sql unique_name_per_organization: "archived_at IS NULL"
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
    defaults [:read, :destroy, update: [:name, :position]]

    read :ordered do
      description "Active stages in funnel order — the board's columns."
      prepare build(sort: [position: :asc, inserted_at: :asc])
    end

    create :create do
      description "Agrega la etapa al final del embudo (position = última + 1)."
      accept [:name, :organization_id]
      change SgAdmin.Groups.Changes.AppendConsolidationStagePosition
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
    bypass SgAdmin.Groups.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if SgAdmin.Groups.Checks.ActorIsAdmin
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

    timestamps()
  end

  relationships do
    belongs_to :organization, SgAdmin.Groups.Organization do
      allow_nil? false
    end

    has_many :profiles, SgAdmin.Accounts.Profile do
      destination_attribute :consolidation_stage_id
    end
  end

  aggregates do
    # "Personas" en /admin/consolidacion: cuántas están hoy en esta etapa.
    count :profiles_count, :profiles
  end

  identities do
    identity :unique_name_per_organization, [:organization_id, :name],
      where: expr(is_nil(archived_at))
  end
end
