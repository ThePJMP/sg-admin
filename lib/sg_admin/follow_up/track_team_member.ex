defmodule SgAdmin.FollowUp.TrackTeamMember do
  @moduledoc """
  Quién opera una ruta (`ETAPA_10.md` §3.1): `:coordinator` asigna, devuelve
  y aprueba el cierre; `:capture` abre casos desde la celebración. No es
  `Membership.role :coordinator` (un rol dentro de un grupo): este vive en
  la ruta, no en el árbol de grupos.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.FollowUp,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshPaperTrail.Resource]

  postgres do
    table "track_team_members"
    repo SgAdmin.Repo

    references do
      reference :track, on_delete: :delete
      reference :profile, on_delete: :delete
    end
  end

  paper_trail do
    change_tracking_mode :changes_only
    store_action_name? true
    ignore_attributes [:inserted_at, :updated_at]
    reference_source? false
    belongs_to_actor :user, SgAdmin.Accounts.User, domain: SgAdmin.Accounts
  end

  actions do
    defaults [:read, :destroy, create: [:track_id, :profile_id, :role], update: [:role]]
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

    attribute :role, :atom do
      constraints one_of: [:coordinator, :capture]
      allow_nil? false
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :track, SgAdmin.FollowUp.FollowUpTrack, allow_nil?: false
    belongs_to :profile, SgAdmin.Accounts.Profile, allow_nil?: false
  end

  identities do
    identity :unique_track_profile, [:track_id, :profile_id]
  end
end
