defmodule SgAdminWeb.Router do
  use SgAdminWeb, :router

  import Oban.Web.Router
  use AshAuthentication.Phoenix.Router

  import AshAuthentication.Plug.Helpers

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {SgAdminWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :load_from_session
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug :load_from_bearer
    plug :set_actor, :user
  end

  scope "/", SgAdminWeb do
    pipe_through :browser

    ash_authentication_live_session :authenticated_routes,
      on_mount: [
        {SgAdminWeb.LiveUserAuth, :live_user_required},
        {SgAdminWeb.LiveUserAuth, :ensure_not_suspended},
        {SgAdminWeb.LiveUserAuth, :ensure_profile},
        {SgAdminWeb.LiveUserAuth, :assign_can_take_attendance}
      ] do
      live "/", HomeLive, :index
      live "/alertas", AttendanceAlertsLive, :index
      live "/asistencia", AsistenciaLive, :index
      live "/personas", PersonasLive, :index
      live "/consolidacion", ConsolidacionLive, :index
      live "/consolidacion/casos/:id", CasoLive, :show
      live "/consolidacion/captura", CapturaLive, :new
      live "/onboarding", OnboardingLive, :index
      live "/profiles/:id", ProfileLive, :show
      live "/events/:id/dashboard", EventDashboardLive, :show
      live "/events/:event_id/attendance", AttendanceLive, :show
      live "/groups/:id/attendance", AttendanceLive, :show
      live "/groups/:id/members", MembersLive, :index
      live "/groups/:id/dashboard", GroupDashboardLive, :show
    end

    ash_authentication_live_session :admin_routes,
      on_mount: [
        {SgAdminWeb.LiveUserAuth, :live_user_required},
        {SgAdminWeb.LiveUserAuth, :ensure_not_suspended},
        {SgAdminWeb.LiveUserAuth, :ensure_profile},
        {SgAdminWeb.LiveUserAuth, :ensure_admin},
        SgAdminWeb.AdminBadgesHook
      ] do
      live "/admin", AdminLive, :index

      live "/admin/eventos", AdminEventsLive, :index
      live "/admin/eventos/nuevo", AdminEventLive, :new
      live "/admin/eventos/:id", AdminEventLive, :show
      live "/admin/tipos", AdminGroupTypesTableLive, :index
      live "/admin/tipos/nueva", AdminGroupTypeLive, :new
      live "/admin/tipos/:id", AdminGroupTypeLive, :show
      live "/admin/grupos", AdminGroupsLive, :index
      live "/admin/grupos/nueva", AdminGroupCreateLive, :new
      live "/admin/grupos/:id", AdminGroupLive, :show
      live "/admin/cargos", AdminTitlesLive, :index
      live "/admin/cargos/nuevo", AdminTitleLive, :new
      live "/admin/cargos/:id", AdminTitleLive, :show

      live "/admin/personas", AdminPeopleLive, :index
      live "/admin/personas/fusionar/:a/:b", AdminMergeLive, :show
      live "/admin/users", AdminUsersLive, :index

      # `mostrarAuditoria` (design_handoff_admin §10): set
      # `config :sg_admin, admin_audit_log: false` to drop the section.
      if Application.compile_env(:sg_admin, :admin_audit_log, true) do
        live "/admin/auditoria", AdminAuditLive, :index
      end

      live "/admin/motivos", AdminAbsenceReasonsLive, :index
      live "/admin/consolidacion", AdminConsolidationStagesLive, :index
      live "/admin/alertas", AdminAlertsConfigLive, :index
    end
  end

  scope "/", SgAdminWeb do
    pipe_through :browser

    # Alta pública sin login (ETAPA_9.md §5e) — fuera de todo
    # `live_session` autenticado a propósito.
    live "/registro/:token", SignupLive, :new
  end

  scope "/api/json" do
    pipe_through [:api]

    forward "/swaggerui", OpenApiSpex.Plug.SwaggerUI,
      path: "/api/json/open_api",
      default_model_expand_depth: 4

    forward "/", SgAdminWeb.AshJsonApiRouter
  end

  scope "/", SgAdminWeb do
    pipe_through :browser

    auth_routes AuthController, SgAdmin.Accounts.User, path: "/auth"
    sign_out_route AuthController

    # Remove these if you'd like to use your own authentication views
    sign_in_route register_path: "/register",
                  gettext_fn: {SgAdminWeb.AuthText, :translate},
                  reset_path: "/reset",
                  auth_routes_prefix: "/auth",
                  on_mount: [{SgAdminWeb.LiveUserAuth, :live_no_user}],
                  overrides: [
                    SgAdminWeb.AuthOverrides,
                    Elixir.AshAuthentication.Phoenix.Overrides.Default
                  ]

    # Remove this if you do not want to use the reset password feature
    reset_route auth_routes_prefix: "/auth",
                gettext_fn: {SgAdminWeb.AuthText, :translate},
                overrides: [
                  SgAdminWeb.AuthOverrides,
                  Elixir.AshAuthentication.Phoenix.Overrides.Default
                ]

    # Remove this if you do not use the confirmation strategy
    confirm_route SgAdmin.Accounts.User, :confirm_new_user,
      auth_routes_prefix: "/auth",
      overrides: [SgAdminWeb.AuthOverrides, Elixir.AshAuthentication.Phoenix.Overrides.Default]

    # Remove this if you do not use the magic link strategy.
    magic_sign_in_route(SgAdmin.Accounts.User, :magic_link,
      auth_routes_prefix: "/auth",
      gettext_fn: {SgAdminWeb.AuthText, :translate},
      overrides: [SgAdminWeb.AuthOverrides, Elixir.AshAuthentication.Phoenix.Overrides.Default]
    )
  end

  # Other scopes may use custom stacks.
  # scope "/api", SgAdminWeb do
  #   pipe_through :api
  # end

  # Enable LiveDashboard and Swoosh mailbox preview in development
  if Application.compile_env(:sg_admin, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: SgAdminWeb.Telemetry
      forward "/mailbox", Plug.Swoosh.MailboxPreview
    end

    scope "/" do
      pipe_through :browser

      oban_dashboard("/oban")
    end
  end
end
