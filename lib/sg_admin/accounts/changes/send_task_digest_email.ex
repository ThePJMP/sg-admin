defmodule SgAdmin.Accounts.Changes.SendTaskDigestEmail do
  @moduledoc """
  Backs `Profile.send_task_digest` — the AshOban trigger's per-profile
  action (`design_handoff_asistencia` ETAPA_9.md §5f). Loads this profile's
  `:pending` `Activity` tasks with `due_on` already past and, if any exist
  and the profile has a linked `User` with an email, sends one digest via
  `SgAdmin.Accounts.Profile.Senders.SendTaskDigestEmail`. No-ops silently
  otherwise (nothing overdue, or a roster-only profile with no login).
  """
  use Ash.Resource.Change
  require Ash.Query

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, profile ->
      profile
      |> overdue_tasks()
      |> maybe_send(profile)

      {:ok, profile}
    end)
  end

  defp overdue_tasks(profile) do
    SgAdmin.FollowUp.Activity
    |> Ash.Query.filter(
      kind == :task and status == :pending and assigned_to_id == ^profile.id and
        due_on <= ^SgAdmin.LocalDate.today()
    )
    |> Ash.Query.sort(due_on: :asc)
    |> Ash.read!(authorize?: false)
  end

  defp maybe_send([], _profile), do: :ok

  defp maybe_send(tasks, profile) do
    profile = Ash.load!(profile, :user, authorize?: false)

    if profile.user && profile.user.email do
      tasks = Ash.load!(tasks, [:profile, :group, :event], authorize?: false)
      SgAdmin.Accounts.Profile.Senders.SendTaskDigestEmail.send(profile, tasks)
    end

    :ok
  end
end
