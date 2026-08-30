defmodule SgAdmin.Accounts.PersonPreviewSettings do
  @moduledoc """
  Global, single-row config for which optional fields the person-preview
  panel (`SgAdminWeb.PersonPreviewComponents`) shows. Unlike `GroupTypeSettings`
  (per-`GroupType`, controls which *memberships* appear), this controls which
  *profile fields* appear, so it isn't scoped to any entity — there's exactly
  one row, fetched via `SgAdmin.Accounts.get_or_create_person_preview_settings/1`
  rather than by id.
  """
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Accounts,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer]

  postgres do
    table "person_preview_settings"
    repo SgAdmin.Repo
  end

  actions do
    defaults [:read]

    create :create do
      accept [:show_phone?, :show_occupation?, :show_address?, :show_member_since?]
    end

    update :update do
      accept [:show_phone?, :show_occupation?, :show_address?, :show_member_since?]
      require_atomic? false
    end
  end

  policies do
    bypass SgAdmin.Groups.Checks.ActorIsAdmin do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action_type(:update) do
      authorize_if always()
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :show_phone?, :boolean do
      default true
      public? true
    end

    attribute :show_occupation?, :boolean do
      default true
      public? true
    end

    attribute :show_address?, :boolean do
      default true
      public? true
    end

    attribute :show_member_since?, :boolean do
      default true
      public? true
    end

    timestamps()
  end
end
