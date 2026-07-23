defmodule SgAdmin.Groups.Meeting do
  @moduledoc """
  An activity's weekly meeting. `week_date` is always the Monday (ISO 8601
  start of week) of the calendar week the meeting belongs to, so at most
  one `Meeting` exists per activity per week (see `unique_activity_week` below).

  Creating a `Meeting` automatically creates an `Attendance` row (default
  `present?: false`) for every active `Membership` of its activity, so the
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
      accept [:week_date, :visitor_count, :activity_id]
      change SgAdmin.Groups.Changes.GenerateAttendances
    end

    action :get_or_create_current, :struct do
      constraints instance_of: __MODULE__
      argument :activity_id, :uuid, allow_nil?: false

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
                      [:activity, :leaders],
                      [:activity, :zone, :leaders],
                      [:activity, :zone, :network, :leaders]
                    ]}
    end

    policy action(:get_or_create_current) do
      authorize_if SgAdmin.Groups.Checks.ActorManagesActivityArgument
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
    belongs_to :activity, SgAdmin.Groups.Activity do
      allow_nil? false
      source_attribute :activity_id
      destination_attribute :id
    end

    has_many :attendances, SgAdmin.Groups.Attendance
  end

  identities do
    identity :unique_activity_week, [:activity_id, :week_date]
  end
end
