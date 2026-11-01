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

  `kind` dice qué significa la etapa sin mirar su nombre: `:initial` es donde
  cae un caso nuevo (exactamente una por ruta, la primera que se crea),
  `:active` es una etapa de trabajo y `:done` / `:lost` son etapas de salida,
  que el envejecimiento ignora. Mover un caso a una de salida todavía no lo
  cierra: el cierre sigue siendo `FollowUpCase.propose_closure` con su motivo.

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

    identity_wheres_to_sql unique_name_per_track: "archived_at IS NULL",
                           one_initial_per_track: "kind = 'initial' AND archived_at IS NULL"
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
    defaults [:read, update: [:name, :position, :requires_report?, :sla_days]]

    destroy :destroy do
      primary? true

      description "Archiva la etapa. La inicial no se puede archivar: primero hay que elegir otra."

      validate SgAdmin.FollowUp.Validations.StageNotInitial
    end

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
      change SgAdmin.FollowUp.Changes.InitialIfFirstStage
    end

    update :set_kind do
      description "Cambia el tipo de la etapa. Marcar otra como inicial releva a la anterior; la inicial no puede dejar de serlo sin reemplazo."
      accept [:kind]
      require_atomic? false
      validate SgAdmin.FollowUp.Validations.InitialStageStaysInitial
      change SgAdmin.FollowUp.Changes.DemoteOtherInitialStages
    end

    update :demote_initial do
      description "Interna: la deja como `:active` cuando otra pasa a ser la inicial."
      accept []
      change set_attribute(:kind, :active)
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

    attribute :kind, :atom do
      description "Qué significa la etapa: inicial (entrada), activa, finalizada o perdida."
      constraints one_of: [:initial, :active, :done, :lost]
      allow_nil? false
      default :active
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

    identity :one_initial_per_track, [:track_id],
      where: expr(kind == :initial and is_nil(archived_at))
  end

  @doc """
  The stage a new case lands in: the one marked `:initial`; with none marked
  (rows created before `kind` existed) the first by position.
  """
  def initial([_ | _] = stages), do: Enum.find(stages, &(&1.kind == :initial)) || hd(stages)
  def initial([]), do: nil
end
