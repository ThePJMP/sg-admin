defmodule SgAdmin.Groups.Changes.GenerateNextRecurrence do
  @moduledoc """
  Backs `Activity.complete` (`design_handoff_asistencia/ETAPA_8.md` §6, 8b):
  when a recurring task (`kind: :task`, `recurrence != :none`) is completed,
  creates the next occurrence — same target/body/assignment, `due_on`
  shifted by the recurrence interval, `status: :pending` — instead of
  scheduling anything. No-ops for a one-off task (`recurrence: :none`) or
  one with no `due_on` to shift from.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, activity ->
      maybe_generate_next(activity)
      {:ok, activity}
    end)
  end

  defp maybe_generate_next(%{kind: :task, recurrence: recurrence, due_on: due_on} = activity)
       when recurrence != :none and not is_nil(due_on) do
    SgAdmin.Groups.Activity
    |> Ash.Changeset.for_create(
      :add_task,
      %{
        body: activity.body,
        due_on: next_due_on(due_on, recurrence),
        recurrence: recurrence,
        profile_id: activity.profile_id,
        group_id: activity.group_id,
        event_id: activity.event_id,
        assigned_to_id: activity.assigned_to_id
      },
      actor: nil,
      authorize?: false
    )
    |> Ash.Changeset.force_change_attribute(:created_by_id, activity.created_by_id)
    |> Ash.create!()
  end

  defp maybe_generate_next(_activity), do: :ok

  defp next_due_on(due_on, :weekly), do: Date.add(due_on, 7)
  defp next_due_on(due_on, :biweekly), do: Date.add(due_on, 14)
  defp next_due_on(due_on, :monthly), do: Date.shift(due_on, month: 1)
end
