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
      live "/alerts", AttendanceAlertsLive, :index
      live "/attendance", AttendanceEntryLive, :index
      live "/people", PeopleLive, :index
      live "/consolidation", ConsolidationLive, :index
      live "/consolidation/cases/:id", CaseLive, :show
      live "/consolidation/capture", CaptureLive, :new
      live "/consolidation/reports", ConsolidationReportsLive, :index
      live "/consolidation/metrics", ConsolidationMetricsLive, :index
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

      live "/admin/events", AdminEventsLive, :index
      live "/admin/events/new", AdminEventLive, :new
      live "/admin/events/:id", AdminEventLive, :show
      live "/admin/group-types", AdminGroupTypesTableLive, :index
      live "/admin/group-types/new", AdminGroupTypeLive, :new
      live "/admin/group-types/:id", AdminGroupTypeLive, :show
      live "/admin/groups", AdminGroupsLive, :index
      live "/admin/groups/new", AdminGroupCreateLive, :new
      live "/admin/groups/:id", AdminGroupLive, :show
      live "/admin/titles", AdminTitlesLive, :index
      live "/admin/titles/new", AdminTitleLive, :new
      live "/admin/titles/:id", AdminTitleLive, :show

      live "/admin/people", AdminPeopleLive, :index
      live "/admin/people/merge/:a/:b", AdminMergeLive, :show
      live "/admin/users", AdminUsersLive, :index

      # `mostrarAuditoria` (design_handoff_admin §10): set
      # `config :sg_admin, admin_audit_log: false` to drop the section.
      if Application.compile_env(:sg_admin, :admin_audit_log, true) do
        live "/admin/audit", AdminAuditLive, :index
      end

      live "/admin/absence-reasons", AdminAbsenceReasonsLive, :index
      live "/admin/consolidation", AdminConsolidationStagesLive, :index
      live "/admin/alerts", AdminAlertsConfigLive, :index
    end
  end

  scope "/", SgAdminWeb do
    pipe_through :browser

    # Alta pública sin login (ETAPA_9.md §5e) — fuera de todo
    # `live_session` autenticado a propósito.
    live "/signup/:token", SignupLive, :new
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
