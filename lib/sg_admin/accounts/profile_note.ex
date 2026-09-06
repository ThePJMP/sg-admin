defmodule SgAdmin.Accounts.ProfileNote do
  @moduledoc """
  A pastoral note a leader writes about a person (`design_handoff_asistencia`
  §7 "Notas del líder"). Free-form follow-up context — "changed work shift,
  the morning service is hard now" — distinct from the structured
  `Attendance.absence_reason`. The profile page shows these interleaved with
  absence-reason notes from capture into one timeline.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Accounts,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "profile_notes"
    repo SgAdmin.Repo

    references do
      reference :profile, on_delete: :delete
      reference :author_profile, on_delete: :nilify
    end
  end

  actions do
    defaults [:read, :destroy]

    create :add do
      accept [:profile_id, :body]
      change SgAdmin.Accounts.Changes.StampNoteAuthor
    end

    update :reassign_to do
      description "Moves this note to another Profile during a duplicate merge (`SgAdmin.Accounts.Profile.merge_into`)."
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

    policy action(:add) do
      authorize_if SgAdmin.Groups.Checks.ActorManagesProfileGroups
    end

    policy action_type(:destroy) do
      forbid_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :body, :string do
      allow_nil? false
      public? true
      constraints max_length: 2000, min_length: 1
    end

    timestamps()
  end

  relationships do
    belongs_to :profile, SgAdmin.Accounts.Profile do
      allow_nil? false
      public? true
    end

    belongs_to :author_profile, SgAdmin.Accounts.Profile do
      allow_nil? true
      public? true
    end
  end
end
