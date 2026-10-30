defmodule SgAdmin.FollowUp.StageTaskTemplate do
  @moduledoc """
  Una tarea que se crea sola cuando un caso entra a una etapa
  (`ETAPA_10.md` §8, 10d): texto, días de plazo contados desde la entrada y a
  quién va. Configurable por etapa — nada de textos en código: cada iglesia
  decide qué se hace en cada paso.

  `assignee` es `:owner` (el responsable del caso) o `:coordinator` (la
  coordinación de la ruta). Qué hacer cuando el caso no tiene responsable, al
  reasignar o al cerrar lo decide `SgAdmin.FollowUp.StageTasks`.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.FollowUp,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshArchival.Resource, AshPaperTrail.Resource]

  postgres do
    table "stage_task_templates"
    repo SgAdmin.Repo

    references do
      reference :stage, on_delete: :delete
    end
  end

  archive do
    exclude_read_actions [:all_including_archived, :archived]
    exclude_destroy_actions [:delete_permanently]
  end

  paper_trail do
    change_tracking_mode :changes_only
    store_action_name? true
    ignore_attributes [:inserted_at, :updated_at]
    reference_source? false
    belongs_to_actor :user, SgAdmin.Accounts.User, domain: SgAdmin.Accounts
  end

  actions do
    defaults [
      :read,
      :destroy,
      create: [:stage_id, :body, :days, :assignee],
      update: [:body, :days, :assignee, :position]
    ]

    read :for_stage do
      argument :stage_id, :uuid, allow_nil?: false
      filter expr(stage_id == ^arg(:stage_id))
      prepare build(sort: [position: :asc, inserted_at: :asc])
    end

    read :all_including_archived do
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

    attribute :body, :string do
      allow_nil? false
      public? true
      constraints min_length: 1, max_length: 500
    end

    attribute :days, :integer do
      description "Días desde que el caso entra a la etapa hasta que vence la tarea."
      allow_nil? false
      default 0
      public? true
      constraints min: 0, max: 365
    end

    attribute :assignee, :atom do
      allow_nil? false
      default :owner
      public? true
      constraints one_of: [:owner, :coordinator]
    end

    attribute :position, :integer do
      allow_nil? false
      default 0
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :stage, SgAdmin.FollowUp.ConsolidationStage, allow_nil?: false, public?: true
  end
end
