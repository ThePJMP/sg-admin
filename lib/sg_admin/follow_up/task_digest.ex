defmodule SgAdmin.FollowUp.TaskDigest do
  @moduledoc """
  Daily digest (`design_handoff_asistencia` ETAPA_9.md §5f). Loads the
  `:pending` `Activity` tasks assigned to a profile whose `due_on` is already
  past, plus the weekly case reports they owe (`CaseReports.pending/1`,
  ETAPA_10.md §12) and, if either exists and the profile has a linked `User`
  with an email, sends one digest (`SgAdmin.FollowUp.TaskDigestEmail`). No-ops
  silently otherwise: nothing owed, or a roster-only profile with no login.

  `SgAdmin.Accounts.Profile.send_task_digest` — the AshOban trigger's
  per-profile action — only delegates here: the schedule iterates profiles,
  but what goes in the email is follow-up data.
  """
  require Ash.Query

  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.CaseReports
  alias SgAdmin.FollowUp.TaskDigestEmail

  @doc "Sends `profile`'s digest if there is something to say. Always returns `:ok`."
  def deliver(profile) do
    maybe_send(overdue_tasks(profile), pending_reports(profile), profile)
  end

  defp overdue_tasks(profile) do
    FollowUp.list_activities!(
      authorize?: false,
      query: [
        filter: [
          kind: :task,
          status: :pending,
          assigned_to_id: profile.id,
          due_on: [less_than_or_equal: SgAdmin.LocalDate.today()]
        ],
        sort: [due_on: :asc]
      ]
    )
  end

  # Cases this profile owns whose weekly report is due and not delivered
  # (`CaseReports.pending/1`) — the nudge for ETAPA_10.md §12.
  defp pending_reports(profile), do: CaseReports.pending(owner_id: profile.id)

  defp maybe_send([], [], _profile), do: :ok

  defp maybe_send(tasks, reports, profile) do
    profile = Ash.load!(profile, :user, authorize?: false)

    if profile.user && profile.user.email do
      tasks = Ash.load!(tasks, [:profile, :group, :event], authorize?: false)
      TaskDigestEmail.send(profile, tasks, reports)
    end

    :ok
  end
end
