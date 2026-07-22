defmodule SgAdmin.Accounts do
  use Ash.Domain,
    otp_app: :sg_admin,
    extensions: [AshPhoenix]

  resources do
    resource SgAdmin.Accounts.Token
    resource SgAdmin.Accounts.User

    resource SgAdmin.Accounts.Profile do
      define :create_profile, action: :create
    end
  end

  forms do
    form :create_profile, args: [:user_id]
  end
end
