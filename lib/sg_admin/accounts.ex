defmodule SgAdmin.Accounts do
  use Ash.Domain,
    otp_app: :sg_admin,
    extensions: [AshPhoenix, AshPaperTrail.Domain]

  require Ash.Query

  forms do
    form :create_profile, args: [:user_id]
    form :update_profile
  end

  # Registro de auditoría (design_handoff_admin §8, PLAN.md Etapa 9): incluye
  # `Profile.Version` en el dominio automáticamente.
  paper_trail do
    include_versions? true
  end

  resources do
    resource SgAdmin.Accounts.Token

    resource SgAdmin.Accounts.User do
      define :set_user_suspended, action: :set_suspended
      define :set_user_admin, action: :set_admin
      define :log_out_user_everywhere, action: :log_out_everywhere, args: [:user]
      define :list_users, action: :read
      define :invite_user_credential, action: :invite
      define :request_magic_link, action: :request_magic_link, args: [:email]
    end

    resource SgAdmin.Accounts.Profile do
      define :create_profile, action: :create
      define :create_roster_member, action: :create_roster_member
      define :create_public_signup, action: :create_public_signup
      define :list_profiles, action: :read
      define :get_profile, action: :read, get_by: :id
      define :get_profile_including_archived, action: :all_including_archived, get_by: :id
      define :get_profile_detail, action: :get_for_detail, args: [:id]
      define :update_profile, action: :update
      define :link_profile_user, action: :link_user
      define :assign_follow_up_owner, action: :assign_follow_up_owner
      define :sync_follow_up_owner, action: :sync_follow_up_owner
      define :set_photo_consent, action: :set_photo_consent
      define :join_household, action: :join_household
      define :leave_household, action: :leave_household
      define :merge_profile_into, action: :merge_into, args: [:target_id]
      define :archive_profile, action: :destroy
      define :unarchive_profile, action: :unarchive
      define :delete_profile_permanently, action: :delete_permanently
    end

    resource SgAdmin.Accounts.Household do
      define :create_household, action: :create, args: [:profile_id]
      define :list_households, action: :read
      define :get_household, action: :read, get_by: :id
      define :update_household, action: :update
      define :destroy_household, action: :destroy
    end
  end

  @doc """
  Profiles whose `name` contains both `first` and `last` (case-insensitive,
  `%`/`_` taken literally). Used to spot likely duplicates before creating a
  ficha. Takes the usual Ash options plus `:limit`.
  """
  def search_profiles_by_name!(first, last, opts \\ []) do
    {limit, opts} = Keyword.pop(opts, :limit)
    first_pattern = "%#{escape_like(first)}%"
    last_pattern = "%#{escape_like(last)}%"

    SgAdmin.Accounts.Profile
    |> Ash.Query.filter(
      fragment("? ILIKE ?", name, ^first_pattern) and fragment("? ILIKE ?", name, ^last_pattern)
    )
    |> then(&if limit, do: Ash.Query.limit(&1, limit), else: &1)
    |> Ash.read!(opts)
  end

  defp escape_like(text), do: String.replace(text, ~r/([\\%_])/, "\\\\\\1")

  @doc """
  An admin invites someone into the system (`design_handoff_admin` §4,
  PLAN.md Etapa 6). Upserts the login `User` for `email`, optionally hangs
  it off a `Profile` — one already in the directory or a freshly created
  ficha — and emails the magic link.

  `link` is one of:

    * `{:existing, profile_id}` — link an existing, unlinked ficha
    * `{:new, attrs}` — create a ficha (`:first_name`, `:paternal_last_name`,
      optionally `:maternal_last_name` / `:phone`) and link it
    * `:none` — a technical administrator with no ficha (§4: can administer,
      but appears in no attendance list and gets no alerts about themselves)

  Offering the existing ficha first is the whole point: creating a `User`
  and a `Profile` separately is how half the duplicates are born.

  Returns `{:ok, user}` / `{:error, reason}`.
  """
  def invite_user(email, link, opts) do
    actor = Keyword.fetch!(opts, :actor)
    email = String.trim(email)

    with {:ok, user} <- invite_user_credential(%{email: email}, authorize?: false),
         {:ok, _} <- attach_profile(link, user, actor),
         :ok <- request_magic_link(email, authorize?: false) do
      {:ok, user}
    end
  end

  defp attach_profile(:none, _user, _actor), do: {:ok, nil}

  defp attach_profile({:existing, profile_id}, user, actor) do
    with {:ok, profile} <- get_profile(profile_id, actor: actor) do
      link_profile_user(profile, %{user_id: user.id}, actor: actor)
    end
  end

  defp attach_profile({:new, attrs}, user, actor) do
    attrs
    |> Map.new()
    |> Map.put(:user_id, user.id)
    |> create_profile(actor: actor)
  end
end
