defmodule SgAdmin.Accounts do
  use Ash.Domain,
    otp_app: :sg_admin

  resources do
    resource SgAdmin.Accounts.Token
    resource SgAdmin.Accounts.User

    resource SgAdmin.Accounts.Profile do
      define :create_profile, action: :create
    end
  end
end
