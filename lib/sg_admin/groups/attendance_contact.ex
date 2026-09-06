defmodule SgAdmin.Groups.AttendanceContact do
  @moduledoc """
  A log entry: leader `by_profile` reached out to `profile` at `contacted_at`
  because an attendance alert flagged them (PLAN.md Etapa 6). This is what
  turns the Alertas screen from a dashboard into a tool — once a contact is
  logged the alert row shows as attended, so a leader knows who's left.

  Not tied to a specific alert or event: the alert engine is a live
  recomputation, but the contact is a fact that happened. The screen treats
  a person as "attended" when they have a contact inside the current alert
  window (`AttendanceAlertSettings.window_weeks`); a fresh lapse after that
  asks for a fresh contact.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Groups,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "attendance_contacts"
    repo SgAdmin.Repo

    references do
      reference :profile, on_delete: :delete
      reference :by_profile, on_delete: :nilify
    end
  end

  actions do
    defaults [:read, :destroy]

    create :log do
      accept [:profile_id, :note]
      change SgAdmin.Groups.Changes.StampContactAuthor
    end

    update :reassign_to do
      description "Moves this contact log to another Profile during a duplicate merge (`SgAdmin.Accounts.Profile.merge_into`)."
      accept []
      require_atomic? false
      argument :profile_id, :uuid, allow_nil?: false
      change set_attribute(:profile_id, arg(:profile_id))
    end
  end

  policies do
    bypass SgAdmin.Groups.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action(:log) do
      authorize_if SgAdmin.Groups.Checks.ActorManagesProfileGroups
    end

    # destroy: admin only (bypass above); no other grant.
    policy action_type(:destroy) do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :contacted_at, :utc_datetime_usec do
      allow_nil? false
      public? true
      default &DateTime.utc_now/0
    end

    attribute :note, :string do
      public? true
      constraints max_length: 500
    end

    timestamps()
  end

  relationships do
    belongs_to :profile, SgAdmin.Accounts.Profile do
      allow_nil? false
      public? true
    end

    belongs_to :by_profile, SgAdmin.Accounts.Profile do
      allow_nil? true
      public? true
    end
  end
end
