defmodule SgAdmin.FollowUp.TrackTeamMember do
  @moduledoc """
  Quién opera una ruta (`ETAPA_10.md` §3.1): `:coordinator` asigna, devuelve
  y aprueba el cierre; `:capture` abre casos desde la celebración. No es
  `Membership.role :coordinator` (un rol dentro de un grupo): este vive en
  la ruta, no en el árbol de grupos.

  `scope_group_id` limita el alcance a una red: el grupo y todo lo que cuelga
  de él. Sin alcance cubre toda la ruta. Quien atiende varias redes (un pastor
  con más de una) tiene una fila por red; lo que cubre es la unión de sus filas
  (`SgAdmin.FollowUp.TeamScope`).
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
      reference :scope_group, on_delete: :delete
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
    defaults [
      :read,
      :destroy,
      create: [:track_id, :profile_id, :role, :scope_group_id],
      update: [:role]
    ]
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

    belongs_to :scope_group, SgAdmin.Groups.Group do
      description "La red que cubre; nulo = toda la ruta."
      allow_nil? true
      public? true
    end
  end

  identities do
    # One row per (route, person, network); `nil` (the whole route) counts as a value.
    identity :unique_track_profile_scope, [:track_id, :profile_id, :scope_group_id],
      nils_distinct?: false
  end
end
