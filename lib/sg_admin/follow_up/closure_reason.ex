defmodule SgAdmin.FollowUp.ClosureReason do
  @moduledoc """
  Motivo con el que se cierra un `FollowUpCase` (Integrado, Se mudó, Sin
  respuesta…), catálogo por ruta (`ETAPA_10.md` §3.1). `outcome` es una
  bandera cerrada (`:success | :lost | :other`) para las métricas — el
  código nunca ramifica por el nombre del motivo.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.FollowUp,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshArchival.Resource, AshPaperTrail.Resource]

  postgres do
    table "closure_reasons"
    repo SgAdmin.Repo

    identity_wheres_to_sql unique_name_per_track: "archived_at IS NULL"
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
      create: [:name, :outcome, :track_id],
      update: [:name, :outcome, :position]
    ]

    read :ordered do
      description "Active reasons of a track, in display order."
      argument :track_id, :uuid, allow_nil?: false
      filter expr(track_id == ^arg(:track_id))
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

    attribute :name, :string do
      allow_nil? false
      public? true
    end

    attribute :outcome, :atom do
      constraints one_of: [:success, :lost, :other]
      allow_nil? false
      default :other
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
    belongs_to :track, SgAdmin.FollowUp.FollowUpTrack, allow_nil?: false
  end

  identities do
    identity :unique_name_per_track, [:track_id, :name], where: expr(is_nil(archived_at))
  end
end
