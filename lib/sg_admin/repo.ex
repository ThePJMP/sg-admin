defmodule SgAdmin.Repo do
  use Ecto.Repo,
    otp_app: :sg_admin,
    adapter: Ecto.Adapters.Postgres
end
