defmodule SgAdmin.Accounts do
  use Ash.Domain,
    otp_app: :sg_admin,
    extensions: [AshPhoenix, AshPaperTrail.Domain]

  forms do
    form :create_profile, args: [:user_id]
    form :update_profile
    form :update_person_preview_settings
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
      define :log_out_user_everywhere, action: :log_out_everywhere, args: [:user]
      define :list_users, action: :read
      define :invite_user_credential, action: :invite
      define :request_magic_link, action: :request_magic_link, args: [:email]
    end

    resource SgAdmin.Accounts.Profile do
      define :create_profile, action: :create
      define :create_roster_member, action: :create_roster_member
      define :list_profiles, action: :read
      define :get_profile, action: :read, get_by: :id
      define :get_profile_detail, action: :get_for_detail, args: [:id]
      define :update_profile, action: :update
      define :link_profile_user, action: :link_user
      define :merge_profile_into, action: :merge_into, args: [:target_id]
      define :set_profile_admin, action: :set_admin
      define :archive_profile, action: :destroy
      define :unarchive_profile, action: :unarchive
      define :delete_profile_permanently, action: :delete_permanently
    end

    resource SgAdmin.Accounts.PersonPreviewSettings do
      define :list_person_preview_settings, action: :read
      define :create_person_preview_settings, action: :create
      define :update_person_preview_settings, action: :update
    end

    resource SgAdmin.Accounts.ProfileNote do
      define :list_profile_notes, action: :read
      define :add_profile_note, action: :add, args: [:profile_id]
    end
  end

  @doc """
  Fetches the single `PersonPreviewSettings` row, creating it with defaults
  on first use. There's no admin-facing way to end up with more than one row
  (only this function and `AdminPersonPreviewSettingsLive` touch the table),
  so taking the first is safe.
  """
  def get_or_create_person_preview_settings(opts \\ []) do
    case list_person_preview_settings!(opts) do
      [settings | _] -> settings
      [] -> create_person_preview_settings!(%{}, Keyword.put(opts, :authorize?, false))
    end
  end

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
         {:ok, _} <- attach_ficha(link, user, actor),
         :ok <- request_magic_link(email, authorize?: false) do
      {:ok, user}
    end
  end

  defp attach_ficha(:none, _user, _actor), do: {:ok, nil}

  defp attach_ficha({:existing, profile_id}, user, actor) do
    with {:ok, profile} <- get_profile(profile_id, actor: actor) do
      link_profile_user(profile, %{user_id: user.id}, actor: actor)
    end
  end

  defp attach_ficha({:new, attrs}, user, actor) do
    attrs
    |> Map.new()
    |> Map.put(:user_id, user.id)
    |> create_profile(actor: actor)
  end
end
