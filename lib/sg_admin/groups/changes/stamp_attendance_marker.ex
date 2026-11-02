defmodule SgAdmin.Groups.Changes.StampAttendanceMarker do
  @moduledoc """
  Records *who* set an `Attendance`'s status and *when*, from the actor's
  `Profile`. `updated_at` can't answer "who" — and the central case of the
  redesign is a supervisor marking on behalf of a group leader who didn't
  report (see the "on behalf of X" banner in `AttendanceLive`).

  No-ops when the actor has no profile (admin-only user, seeds): there is no
  meaningful person to attribute the mark to.
  """
  use Ash.Resource.Change

  alias SgAdmin.Accounts.Checks.ActorProfile

  @impl true
  def change(changeset, _opts, context) do
    profile_id = ActorProfile.id(context.actor)

    cond do
      Ash.Changeset.get_attribute(changeset, :status) == :unmarked ->
        changeset
        |> Ash.Changeset.force_change_attribute(:marked_by_profile_id, nil)
        |> Ash.Changeset.force_change_attribute(:marked_at, nil)

      is_nil(profile_id) ->
        changeset

      true ->
        changeset
        |> Ash.Changeset.force_change_attribute(:marked_by_profile_id, profile_id)
        |> Ash.Changeset.force_change_attribute(:marked_at, DateTime.utc_now())
    end
  end
end
