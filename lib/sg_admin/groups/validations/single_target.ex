defmodule SgAdmin.Groups.Validations.SingleTarget do
  @moduledoc """
  At most one of `profile_id` / `group_id` / `event_id` may be set on an
  `Activity` (`design_handoff_asistencia/ETAPA_8.md` §2) — a person, a
  group, or an event, never more than one. All three nil is valid too: a
  target-less activity is the actor's own personal note/task.
  """
  use Ash.Resource.Validation

  @impl true
  def atomic(_changeset, _opts, _context) do
    {:not_atomic, "requires reading multiple attributes off the changeset"}
  end

  @impl true
  def validate(changeset, _opts, _context) do
    targets =
      [:profile_id, :group_id, :event_id]
      |> Enum.map(fn field ->
        Ash.Changeset.get_attribute(changeset, field) || Ash.Changeset.get_data(changeset, field)
      end)
      |> Enum.reject(&is_nil/1)

    if length(targets) > 1 do
      {:error,
       field: :profile_id,
       message: "solo puede apuntar a una persona, un grupo o un evento a la vez"}
    else
      :ok
    end
  end
end
