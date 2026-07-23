defmodule SgAdmin.Accounts do
  use Ash.Domain,
    otp_app: :sg_admin,
    extensions: [AshPhoenix]

  resources do
    resource SgAdmin.Accounts.Token
    resource SgAdmin.Accounts.User

    resource SgAdmin.Accounts.Profile do
      define :create_profile, action: :create
      define :create_roster_member, action: :create_roster_member
      define :list_profiles, action: :read
      define :get_profile, action: :read, get_by: :id
      define :update_profile, action: :update
    end
  end

  forms do
    form :create_profile, args: [:user_id]
  end
end
