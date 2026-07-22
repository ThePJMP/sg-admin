defmodule SgAdmin.Application do
  # See https://elixir.hexdocs.pm/Application.html
  # for more information on OTP Applications
  @moduledoc false

  use Application

  @impl true
  def start(_type, _args) do
    children = [
      SgAdminWeb.Telemetry,
      SgAdmin.Repo,
      {DNSCluster, query: Application.get_env(:sg_admin, :dns_cluster_query) || :ignore},
      {Oban,
       AshOban.config(
         Application.fetch_env!(:sg_admin, :ash_domains),
         Application.fetch_env!(:sg_admin, Oban)
       )},
      {Phoenix.PubSub, name: SgAdmin.PubSub},
      # Start a worker by calling: SgAdmin.Worker.start_link(arg)
      # {SgAdmin.Worker, arg},
      # Start to serve requests, typically the last entry
      SgAdminWeb.Endpoint,
      {AshAuthentication.Supervisor, [otp_app: :sg_admin]}
    ]

    # See https://elixir.hexdocs.pm/Supervisor.html
    # for other strategies and supported options
    opts = [strategy: :one_for_one, name: SgAdmin.Supervisor]
    Supervisor.start_link(children, opts)
  end

  # Tell Phoenix to update the endpoint configuration
  # whenever the application is updated.
  @impl true
  def config_change(changed, _new, removed) do
    SgAdminWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
