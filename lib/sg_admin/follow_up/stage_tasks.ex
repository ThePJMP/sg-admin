defmodule SgAdmin.FollowUp.StageTasks do
  @moduledoc """
  The tasks a case receives from its stage's `StageTaskTemplate`s
  (`ETAPA_10.md` §8, 10d). Three moments, called from the `FollowUpCase`
  changes that already log each transition:

    * `enter_stage/2` — the case opened or moved to a stage: one pending task
      per template, due `days` from today. A template that already has a
      pending task on this case is skipped, so moving back and forth never
      duplicates.
    * `rebuild_owner_tasks/2` — the owner changed: the pending tasks of
      `:owner` templates are cancelled and created again for whoever owns the
      case now (same due date), so nothing stays with the previous owner.
    * `cancel_pending/1` — the case closed (or its capture was undone): its
      pending template tasks are cancelled so the daily digest stops chasing
      something finished.

  An `:owner` template on a case with no owner, and every `:coordinator`
  template, go to the route's coordinators — one task each, so it never
  depends on a single person. With no coordinators either, nothing is
  created. Moving a case on leaves the previous stage's pending tasks alone:
  whoever has them decides if they still matter.

  Everything runs with `authorize?: false`: the case action's policy already
  decided the actor may act; these are consequences, not user input.
  """
  require Ash.Query

  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.{Activity, TrackTeamMember}

  @doc "Creates the tasks of the case's current stage. Returns `:ok`."
  def enter_stage(%{stage_id: nil}, _actor), do: :ok

  def enter_stage(case, actor) do
    templates = FollowUp.list_stage_task_templates!(case.stage_id, authorize?: false)
    already = case |> pending_tasks() |> MapSet.new(& &1.stage_task_template_id)
    due_from = SgAdmin.LocalDate.today()

    for template <- templates, not MapSet.member?(already, template.id) do
      create_tasks(case, template, Date.add(due_from, template.days), actor)
    end

    :ok
  end

  @doc "Re-creates the pending `:owner` tasks for the case's (new) owner. Returns `:ok`."
  def rebuild_owner_tasks(case, actor) do
    owner_tasks =
      case
      |> pending_tasks()
      |> Ash.load!(:stage_task_template, authorize?: false)
      |> Enum.filter(&(&1.stage_task_template && &1.stage_task_template.assignee == :owner))

    Enum.each(owner_tasks, &FollowUp.cancel_activity!(&1, authorize?: false))

    owner_tasks
    |> Enum.uniq_by(&{&1.stage_task_template_id, &1.due_on})
    |> Enum.each(&create_tasks(case, &1.stage_task_template, &1.due_on, actor))

    :ok
  end

  @doc "Cancels every pending template task of the case. Returns `:ok`."
  def cancel_pending(case) do
    case |> pending_tasks() |> Enum.each(&FollowUp.cancel_activity!(&1, authorize?: false))
    :ok
  end

  defp pending_tasks(case) do
    Activity
    |> Ash.Query.filter(
      follow_up_case_id == ^case.id and status == :pending and
        not is_nil(stage_task_template_id)
    )
    |> Ash.read!(authorize?: false)
  end

  defp create_tasks(case, template, due_on, actor) do
    for profile_id <- assignees(case, template) do
      FollowUp.add_template_task!(
        %{
          body: template.body,
          due_on: due_on,
          profile_id: case.profile_id,
          assigned_to_id: profile_id,
          follow_up_case_id: case.id,
          stage_task_template_id: template.id
        },
        actor: actor,
        authorize?: false
      )
    end
  end

  defp assignees(%{owner_id: owner_id}, %{assignee: :owner}) when not is_nil(owner_id),
    do: [owner_id]

  defp assignees(case, _template), do: coordinator_ids(case.track_id)

  defp coordinator_ids(track_id) do
    TrackTeamMember
    |> Ash.Query.filter(track_id == ^track_id and role == :coordinator)
    |> Ash.Query.select([:profile_id])
    |> Ash.read!(authorize?: false)
    |> Enum.map(& &1.profile_id)
    |> Enum.uniq()
  end
end
