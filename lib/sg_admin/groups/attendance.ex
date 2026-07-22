defmodule SgAdmin.Groups.Attendance do
  @moduledoc """
  Whether a `Member` was present at a `Meeting`. Rows are created
  automatically for every active member when their group's `Meeting` is
  created (see `SgAdmin.Groups.Meeting`); the attendance-capture screen only
  ever updates existing rows.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "attendances"
    repo SgAdmin.Repo
  end

  actions do
    defaults [:read, :destroy, create: [:present?, :meeting_id, :member_id], update: [:present?]]
  end

  policies do
    bypass SgAdmin.Groups.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action_type([:create, :update, :destroy]) do
      authorize_if {SgAdmin.Groups.Checks.ActorManagesVia,
                    paths: [
                      [:meeting, :group, :leaders],
                      [:meeting, :group, :zone, :leaders],
                      [:meeting, :group, :zone, :network, :leaders]
                    ]}
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :present?, :boolean do
      allow_nil? false
      default false
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :meeting, SgAdmin.Groups.Meeting do
      allow_nil? false
    end

    belongs_to :member, SgAdmin.Groups.Member do
      allow_nil? false
    end
  end

  identities do
    identity :unique_meeting_member, [:meeting_id, :member_id]
  end
end
