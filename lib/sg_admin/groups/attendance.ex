defmodule SgAdmin.Groups.Attendance do
  @moduledoc """
  Whether a `Membership` was present, absent, or justified-absent at a
  `Meeting`. Rows are created automatically for every active membership when
  their activity's `Meeting` is created (see `SgAdmin.Groups.Meeting`); the
  attendance-capture screen only ever updates existing rows.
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
    defaults [
      :read,
      :destroy,
      create: [:status, :meeting_id, :membership_id],
      update: [:status, :absence_reason, :absence_reason_note]
    ]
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
                      [:meeting, :activity, :leaders],
                      [:meeting, :activity, :zone, :leaders],
                      [:meeting, :activity, :zone, :network, :leaders]
                    ]}
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :status, :atom do
      constraints one_of: [:unmarked, :present, :absent, :justified]
      allow_nil? false
      default :unmarked
      public? true
    end

    attribute :absence_reason, :atom do
      constraints one_of: [:illness, :travel, :work_or_study, :family, :other]
      public? true
    end

    attribute :absence_reason_note, :string do
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :meeting, SgAdmin.Groups.Meeting do
      allow_nil? false
    end

    belongs_to :membership, SgAdmin.Groups.Membership do
      allow_nil? false
    end
  end

  identities do
    identity :unique_meeting_membership, [:meeting_id, :membership_id]
  end
end
