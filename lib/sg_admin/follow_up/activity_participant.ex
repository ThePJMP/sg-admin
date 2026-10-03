defmodule SgAdmin.FollowUp.ActivityParticipant do
  @moduledoc """
  Join resource: who was present for an `Activity` — distinct from
  `Activity.created_by_id` (who *registered* it in the system)
  (Etapa 9c, participantes múltiples (commit fee688b)). Managed
  entirely through `Activity`'s own actions (`log`, `add_task`,
  `add_participant`/`remove_participant`) via
  `Changes.AttachActivityParticipants` and friends — no direct-use actions
  of its own, so create/destroy are forbidden outside the admin bypass.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.FollowUp,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "activity_participants"
    repo SgAdmin.Repo

    references do
      reference :activity, on_delete: :delete
      reference :profile, on_delete: :delete
    end
  end

  actions do
    defaults [:read, :destroy, create: [:activity_id, :profile_id]]
  end

  policies do
    bypass SgAdmin.Accounts.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action_type([:create, :destroy]) do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    timestamps()
  end

  relationships do
    belongs_to :activity, SgAdmin.FollowUp.Activity do
      allow_nil? false
      public? true
    end

    belongs_to :profile, SgAdmin.Accounts.Profile do
      allow_nil? false
      public? true
    end
  end

  identities do
    identity :unique_activity_profile, [:activity_id, :profile_id]
  end
end
