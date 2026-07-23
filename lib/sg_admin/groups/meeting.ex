defmodule SgAdmin.Groups.Meeting do
  @moduledoc """
  A group's weekly meeting. `week_date` is always the Monday (ISO 8601
  start of week) of the calendar week the meeting belongs to, so at most
  one `Meeting` exists per group per week (see `unique_group_week` below).

  Creating a `Meeting` automatically creates an `Attendance` row (default
  `present?: false`) for every active `Member` of its group, so the
  attendance-capture screen only ever toggles existing rows.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "meetings"
    repo SgAdmin.Repo
  end

  actions do
    defaults [:read, :destroy, update: [:visitor_count, :notes]]

    create :create do
      accept [:week_date, :visitor_count, :group_id]
      change SgAdmin.Groups.Changes.GenerateAttendances
    end

    action :get_or_create_current, :struct do
      constraints instance_of: __MODULE__
      argument :group_id, :uuid, allow_nil?: false

      run SgAdmin.Groups.Actions.GetOrCreateCurrentMeeting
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
      authorize_if {SgAdmin.Groups.Checks.ActorManagesVia,
                    paths: [
                      [:group, :leaders],
                      [:group, :zone, :leaders],
                      [:group, :zone, :network, :leaders]
                    ]}
    end

    policy action(:get_or_create_current) do
      authorize_if SgAdmin.Groups.Checks.ActorManagesGroupArgument
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :week_date, :date do
      allow_nil? false
      public? true
    end

    attribute :visitor_count, :integer do
      allow_nil? false
      default 0
      public? true
    end

    attribute :notes, :string do
      public? true
    end

    timestamps()
  end

  relationships do
    belongs_to :group, SgAdmin.Groups.Group do
      allow_nil? false
    end

    has_many :attendances, SgAdmin.Groups.Attendance
  end

  identities do
    identity :unique_group_week, [:group_id, :week_date]
  end
end
