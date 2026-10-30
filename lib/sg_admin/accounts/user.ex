defmodule SgAdmin.Accounts.User do
  use Ash.Resource,
    otp_app: :sg_admin,
    domain: SgAdmin.Accounts,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAuthentication, AshPaperTrail.Resource]

  authentication do
    add_ons do
      log_out_everywhere do
        apply_on_password_change? true
      end
    end

    tokens do
      enabled? true
      token_resource SgAdmin.Accounts.Token
      signing_secret SgAdmin.Secrets
      store_all_tokens? true
      require_token_presence_for_authentication? true
    end

    strategies do
      magic_link do
        identity_field :email
        # Solo con invitación: `Accounts.invite_user/3` crea la credencial.
        registration_enabled? false
        require_interaction? true

        sender SgAdmin.Accounts.User.Senders.SendMagicLinkEmail
      end

      remember_me :remember_me
    end
  end

  postgres do
    table "users"
    repo SgAdmin.Repo
  end

  # Registro de auditoría (design_handoff_admin §8, PLAN.md Etapa 9): quién
  # invitó, suspendió o cambió los permisos de una cuenta. El sign-in por
  # enlace mágico se ignora — es ruido, no una acción administrativa.
  paper_trail do
    change_tracking_mode :changes_only
    store_action_name? true
    ignore_attributes [:inserted_at, :updated_at, :last_signed_in_at]
    ignore_actions [:record_sign_in]
    reference_source? false
    belongs_to_actor :user, SgAdmin.Accounts.User, domain: SgAdmin.Accounts
  end

  actions do
    defaults [:read]

    update :set_suspended do
      description "Suspends or restores access, driven by the linked Profile's archive state."
      accept [:suspended?]
    end

    update :set_admin do
      description "Grants or revokes system-administration authority. Admin only — see policies."
      accept [:admin]
    end

    create :invite do
      description """
      Admin creates a login credential (`design_handoff_admin` §4, PLAN.md
      Etapa 6). Upserts on the email so re-inviting an address is idempotent.
      The linked `Profile` and the magic-link email are handled by
      `SgAdmin.Accounts.invite_user/3`, not here.
      """

      accept [:email]
      upsert? true
      upsert_identity :unique_email
      upsert_fields []
    end

    read :get_by_subject do
      description "Get a user by the subject claim in a JWT"
      argument :subject, :string, allow_nil?: false
      get? true
      prepare AshAuthentication.Preparations.FilterBySubject
    end

    read :get_by_email do
      description "Looks up a user by their email"
      get_by :email
    end

    # Sin registro abierto la librería exige una acción de lectura: solo entra
    # quien ya tiene credencial (`invite`).
    read :sign_in_with_magic_link do
      description "Sign in an invited user with magic link."
      get? true

      argument :token, :string do
        description "The token from the magic link that was sent to the user"
        allow_nil? false
      end

      argument :remember_me, :boolean do
        description "Whether to generate a remember me token"
        allow_nil? true
      end

      prepare AshAuthentication.Strategy.MagicLink.SignInPreparation

      prepare {AshAuthentication.Strategy.RememberMe.MaybeGenerateTokenPreparation,
               strategy_name: :remember_me}

      # Feeds the "Último acceso" column of the admin Usuarios table
      # (`design_handoff_admin` §3, PLAN.md Etapa 6). Va después de las
      # preparaciones de arriba para conservar su metadata (tokens).
      prepare fn query, _context ->
        Ash.Query.after_action(query, fn _query, records ->
          {:ok, Enum.map(records, &stamp_sign_in/1)}
        end)
      end

      metadata :token, :string do
        allow_nil? false
      end
    end

    update :record_sign_in do
      accept []
      change set_attribute(:last_signed_in_at, &DateTime.utc_now/0)
    end

    action :request_magic_link do
      argument :email, :ci_string do
        allow_nil? false
      end

      run AshAuthentication.Strategy.MagicLink.Request
    end
  end

  policies do
    bypass AshAuthentication.Checks.AshAuthenticationInteraction do
      authorize_if always()
    end

    bypass SgAdmin.Accounts.Checks.ActorIsAdmin do
      authorize_if always()
    end

    # Explicit, so neither privileged mutation ever falls through to a broad
    # `action_type(:update)` policy added later — they are admin-only, period.
    policy action([:set_admin, :set_suspended]) do
      authorize_if SgAdmin.Accounts.Checks.ActorIsAdmin
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :email, :ci_string do
      allow_nil? false
      public? true
    end

    # Set when the linked `Profile` is archived with a user attached
    # (`SgAdmin.Accounts.Changes.SetLinkedUserSuspended`, PLAN.md Etapa 2c).
    # Existing sessions die immediately (`log_out_everywhere` revokes their
    # tokens); `SgAdminWeb.LiveUserAuth` blocks any further navigation.
    # Cleared when the profile is unarchived.
    attribute :suspended?, :boolean do
      allow_nil? false
      default false
      public? true
    end

    # System-administration authority lives on the credential, not the person
    # (`design_handoff_admin` §4). Checked by
    # `SgAdmin.Accounts.Checks.ActorIsAdmin`; `Profile.admin` is a read-only
    # calculation that mirrors it for the layout and reports.
    attribute :admin, :boolean do
      allow_nil? false
      default false
      public? true
    end

    # Stamped by `sign_in_with_magic_link`; `nil` until the invited user
    # first signs in ("Nunca" in the admin Usuarios table).
    attribute :last_signed_in_at, :utc_datetime_usec do
      public? true
    end
  end

  relationships do
    has_one :profile, SgAdmin.Accounts.Profile
  end

  identities do
    identity :unique_email, [:email]
  end

  @doc false
  def stamp_sign_in(user) do
    updated = Ash.update!(user, %{}, action: :record_sign_in, authorize?: false)
    %{updated | __metadata__: user.__metadata__}
  end
end
