defmodule SgAdmin.Mailer do
  use Swoosh.Mailer, otp_app: :sg_admin

  @doc """
  A blank email already addressed from the configured sender
  (`config :sg_admin, :mail_from`, set from `MAIL_FROM_*` in production).
  """
  def new_email do
    Swoosh.Email.new(from: Application.fetch_env!(:sg_admin, :mail_from))
  end
end
