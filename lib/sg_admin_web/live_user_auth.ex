defmodule SgAdminWeb.LiveUserAuth do
  @moduledoc """
  Helpers for authenticating users in LiveViews.
  """

  import Phoenix.Component
  use SgAdminWeb, :verified_routes

  # This is used for nested liveviews to fetch the current user.
  # To use, place the following at the top of that liveview:
  # on_mount {SgAdminWeb.LiveUserAuth, :current_user}
  def on_mount(:current_user, _params, session, socket) do
    {:cont, AshAuthentication.Phoenix.LiveSession.assign_new_resources(socket, session)}
  end

  def on_mount(:live_user_optional, _params, _session, socket) do
    if socket.assigns[:current_user] do
      {:cont, socket}
    else
      {:cont, assign(socket, :current_user, nil)}
    end
  end

  def on_mount(:live_user_required, _params, _session, socket) do
    if socket.assigns[:current_user] do
      {:cont, socket}
    else
      {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/sign-in")}
    end
  end

  def on_mount(:live_no_user, _params, _session, socket) do
    if socket.assigns[:current_user] do
      {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/")}
    else
      {:cont, assign(socket, :current_user, nil)}
    end
  end

  # Requires `:live_user_required` to have already run. Archiving a `Profile`
  # with a linked `User` sets `suspended?` and revokes their tokens
  # (`SgAdmin.Accounts.Changes.SetLinkedUserSuspended`, PLAN.md Etapa 2c) — the
  # token revocation already kills a *new* page load, but an already-connected
  # LiveView socket keeps its assigns until it navigates again, so this catches
  # that case on the next `live_navigate`. Sent to the sign-out confirmation
  # page rather than force-signed-out, since sign-out is a `DELETE` a redirect
  # can't perform.
  def on_mount(:ensure_not_suspended, _params, _session, socket) do
    if socket.assigns.current_user.suspended? do
      {:halt,
       socket
       |> Phoenix.LiveView.put_flash(
         :error,
         "Tu acceso fue suspendido. Contacta a un administrador."
       )
       |> Phoenix.LiveView.redirect(to: ~p"/sign-out")}
    else
      {:cont, socket}
    end
  end

  # Requires `:live_user_required` to have already run, so `current_user` is
  # assigned. Redirects to onboarding until the user has a `Profile` (name),
  # skipping the check on the onboarding page itself to avoid a loop.
  def on_mount(:ensure_profile, _params, _session, %{view: SgAdminWeb.OnboardingLive} = socket) do
    {:cont, socket}
  end

  def on_mount(:ensure_profile, _params, _session, socket) do
    profile =
      Ash.load!(socket.assigns.current_user, [profile: [:admin]], authorize?: false).profile

    if profile do
      # Cached on the actor so contact-field policies don't re-walk the group
      # tree per record; see `ActorManagesMembershipGroup.managed_group_ids_for/1`.
      user =
        Ash.Resource.put_metadata(
          socket.assigns.current_user,
          :managed_group_ids,
          SgAdmin.Groups.Checks.ActorManagesMembershipGroup.managed_group_ids(profile.id)
        )

      {:cont, socket |> assign(:current_user, user) |> assign(:current_profile, profile)}
    else
      {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/onboarding")}
    end
  end

  # Administration authority is on the `User` (`design_handoff_admin` §4), not
  # the person. `:ensure_profile` still runs first so the admin shell has a
  # name to show — a technical admin without a ficha can drive the domain but
  # not this UI.
  def on_mount(:ensure_admin, _params, _session, socket) do
    if socket.assigns.current_user.admin do
      {:cont, socket}
    else
      {:halt, Phoenix.LiveView.redirect(socket, to: ~p"/")}
    end
  end

  # `design_handoff_admin` §14: group roles are hierarchical (Coordinador >
  # Líder > Sublíder > Miembro) and only Líder-and-above take attendance — a
  # Sublíder shouldn't even see the action. Assigns `@can_take_attendance?`
  # once per LiveView mount (via `Layouts.dashboard`'s nav) so every
  # `:authenticated_routes` screen can hide "Tomar asistencia" for a pure
  # Sublíder. Admins always see it (their bypass already lets them mark
  # attendance anywhere). Requires `:ensure_profile` to have already run.
  def on_mount(
        :assign_can_take_attendance,
        _params,
        _session,
        %{view: SgAdminWeb.OnboardingLive} = socket
      ) do
    {:cont, socket}
  end

  def on_mount(:assign_can_take_attendance, _params, _session, socket) do
    profile = socket.assigns.current_profile

    can_take_attendance? =
      profile.admin || SgAdmin.Groups.leader_of_any_group?(profile.id, authorize?: false)

    {:cont, assign(socket, :can_take_attendance?, can_take_attendance?)}
  end
end
