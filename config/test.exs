import Config
config :sg_admin, Oban, testing: :manual
# The nav's async alert count would query after a test's sandbox connection is
# gone; `AlertCountBadgeTest` turns it back on.
config :sg_admin, load_nav_alert_count?: false
config :sg_admin, token_signing_secret: "3Xl/MZiBqLH5uo6GlvyUjp32IgTTnOmO"
# Mensaje sugerido con IA: apagado por defecto (sin llave) y sin red — los
# tests que lo prenden ponen `api_key` y responden con `Req.Test`.
config :sg_admin, SgAdmin.AI,
  api_key: nil,
  model: "test-model",
  rate_limit: {20, :timer.hours(1)},
  req_options: [plug: {Req.Test, SgAdmin.AI.Anthropic}]

config :bcrypt_elixir, log_rounds: 1
config :ash, policies: [show_policy_breakdowns?: true], disable_async?: true

# Configure your database
#
# The MIX_TEST_PARTITION environment variable can be used
# to provide built-in test partitioning in CI environment.
# Run `mix help test` for more information.
config :sg_admin, SgAdmin.Repo,
  username: "postgres",
  password: "postgres",
  hostname: "localhost",
  database: "sg_admin_test#{System.get_env("MIX_TEST_PARTITION")}",
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

# We don't run a server during test. If one is required,
# you can enable the server option below.
config :sg_admin, SgAdminWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "58RH1W/jCgqoDNwDm+nfF9K+CPFrXJw/p+QwoX2tVBUqqkicayixJRXpPxnZ2IWM",
  server: false

# In test we don't send emails
config :sg_admin, SgAdmin.Mailer, adapter: Swoosh.Adapters.Test

# Disable swoosh api client as it is only required for production adapters
config :swoosh, :api_client, false

# Print only warnings and errors during test
config :logger, level: :warning

# Initialize plugs at runtime for faster test compilation
config :phoenix, :plug_init_mode, :runtime

# Enable helpful, but potentially expensive runtime checks
config :phoenix_live_view,
  enable_expensive_runtime_checks: true

# Sort query params output of verified routes for robust url comparisons
config :phoenix,
  sort_verified_routes_query_params: true
