defmodule SgAdminWeb.Helpers.ActivityLabels do
  @moduledoc """
  Spanish labels for `SgAdmin.FollowUp.Activity` rows, shared by every screen
  that lists them (`ProfileLive`'s timeline, the group/event feed).
  """
  alias SgAdminWeb.Helpers.EsDate

  def tag(%{kind: :note}), do: nil
  def tag(%{kind: :call, outcome: :not_reached}), do: "Llamada · no contestó"
  def tag(%{kind: :visit, outcome: :not_reached}), do: "Visita · no estaba"
  def tag(%{kind: :call}), do: "Llamada"
  def tag(%{kind: :visit}), do: "Visita"
  def tag(%{kind: :message}), do: "Mensaje"
  def tag(%{kind: :handoff}), do: "Responsable"
  def tag(%{kind: :stage_change}), do: "Paso"
  def tag(%{kind: :case_opened}), do: "Seguimiento abierto"
  def tag(%{kind: :case_closed}), do: "Seguimiento cerrado"
  def tag(%{kind: :case_update}), do: "Seguimiento"

  def tag(%{kind: :task, status: :done}), do: "Tarea · hecha"
  def tag(%{kind: :task, status: :cancelled}), do: "Tarea · cancelada"

  def tag(%{kind: :task} = task) do
    who = task.assigned_to && " · #{task.assigned_to.name}"
    due = task.due_on && " · vence #{EsDate.short(task.due_on)}"
    "Tarea#{who}#{due}"
  end

  @doc """
  "Ana y Luis" / "Ana, Luis y Pedro" — who was actually there, distinct from
  the author. `nil` for rows with no participants (e.g. `:handoff` entries).
  """
  def participants([]), do: nil
  def participants(nil), do: nil

  def participants(participants) do
    names = participants |> Enum.map(& &1.name) |> Enum.sort()
    {last, init} = List.pop_at(names, -1)

    case init do
      [] -> last
      _ -> Enum.join(init, ", ") <> " y " <> last
    end
  end

  @doc "Who to credit: the participants if any, else the author."
  def author(activity) do
    participants(activity.participants) || (activity.created_by && activity.created_by.name)
  end
end
