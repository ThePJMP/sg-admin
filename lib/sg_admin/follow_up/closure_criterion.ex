defmodule SgAdmin.FollowUp.ClosureCriterion do
  @moduledoc """
  Un requisito para cerrar un caso de una ruta (`ETAPA_10.md` §3.3 y §12).
  Vocabulario **cerrado** de `kind` con `params` validados por tipo; la ruta
  los combina como quiera, pero un tipo nuevo requiere código — ese es el
  equilibrio entre flexibilidad y poder rastrear. `label` es el texto que ve
  el líder ("Asistió a su grupo", "Lecciones del manual").

  | kind              | params                                              | se evalúa |
  |-------------------|-----------------------------------------------------|-----------|
  | `:attendance`     | `count`, `weeks?`, `event_ids?` (default: eventos que definen presencia) | solo |
  | `:membership`     | `group_type_id`, `include_guests?`                  | solo |
  | `:activity_count` | `count`, `kinds` (call/visit/message/note)          | solo |
  | `:time_elapsed`   | `days`                                              | solo |
  | `:manual_check`   | —                                                   | lo marca un líder |
  | `:manual_count`   | `target` (contador con meta, p. ej. lecciones)      | lo actualiza un líder |

  Nada aquí conoce "HdC", "celebración" ni "manual": son etiquetas y
  parámetros de la configuración de cada ruta.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.FollowUp,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshArchival.Resource, AshPaperTrail.Resource]

  @kinds [:attendance, :membership, :activity_count, :time_elapsed, :manual_check, :manual_count]

  postgres do
    table "closure_criteria"
    repo SgAdmin.Repo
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
    defaults [:read, :destroy]

    read :ordered do
      description "Active criteria of a track, in display order."
      argument :track_id, :uuid, allow_nil?: false
      filter expr(track_id == ^arg(:track_id))
      prepare build(sort: [position: :asc, inserted_at: :asc])
    end

    create :create do
      accept [:track_id, :kind, :label, :params, :required?]
      change SgAdmin.FollowUp.Changes.CastCriterionParams
      change SgAdmin.FollowUp.Changes.AppendCriterionPosition
    end

    update :update do
      accept [:label, :params, :required?, :position]
      require_atomic? false
      change SgAdmin.FollowUp.Changes.CastCriterionParams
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

    attribute :kind, :atom do
      constraints one_of: @kinds
      allow_nil? false
      public? true
    end

    attribute :label, :string do
      allow_nil? false
      public? true
      constraints max_length: 120
    end

    attribute :params, :map do
      allow_nil? false
      default %{}
      public? true
    end

    attribute :required?, :boolean do
      allow_nil? false
      default true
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

  @doc "The closed vocabulary of criterion kinds."
  def kinds, do: @kinds
end
