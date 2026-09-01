defmodule SgAdmin.Accounts do
  use Ash.Domain,
    otp_app: :sg_admin,
    extensions: [AshPhoenix]

  forms do
    form :create_profile, args: [:user_id]
    form :update_profile
    form :update_person_preview_settings
  end

  resources do
    resource SgAdmin.Accounts.Token

    resource SgAdmin.Accounts.User do
      define :set_user_suspended, action: :set_suspended
      define :log_out_user_everywhere, action: :log_out_everywhere, args: [:user]
    end

    resource SgAdmin.Accounts.Profile do
      define :create_profile, action: :create
      define :create_roster_member, action: :create_roster_member
      define :list_profiles, action: :read
      define :get_profile, action: :read, get_by: :id
      define :get_profile_detail, action: :get_for_detail, args: [:id]
      define :update_profile, action: :update
      define :set_profile_admin, action: :set_admin
      define :unarchive_profile, action: :unarchive
      define :delete_profile_permanently, action: :delete_permanently
    end

    resource SgAdmin.Accounts.PersonPreviewSettings do
      define :list_person_preview_settings, action: :read
      define :create_person_preview_settings, action: :create
      define :update_person_preview_settings, action: :update
    end

    resource SgAdmin.Accounts.ProfileNote do
      define :list_profile_notes, action: :read
      define :add_profile_note, action: :add, args: [:profile_id]
    end
  end

  @doc """
  Fetches the single `PersonPreviewSettings` row, creating it with defaults
  on first use. There's no admin-facing way to end up with more than one row
  (only this function and `AdminPersonPreviewSettingsLive` touch the table),
  so taking the first is safe.
  """
  def get_or_create_person_preview_settings(opts \\ []) do
    case list_person_preview_settings!(opts) do
      [settings | _] -> settings
      [] -> create_person_preview_settings!(%{}, Keyword.put(opts, :authorize?, false))
    end
  end
end
