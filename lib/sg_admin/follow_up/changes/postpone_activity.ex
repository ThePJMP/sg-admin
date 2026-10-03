defmodule SgAdmin.FollowUp.Changes.PostponeActivity do
  @moduledoc """
  Backs `Activity.postpone` — the "Posponer" action in Hoy's "Pendientes"
  section (`design_handoff_asistencia/ETAPA_8.md` §4b). Bumps `due_on` a
  week out from whatever it already is, or from today if it had none.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    due_on = Ash.Changeset.get_data(changeset, :due_on) || SgAdmin.LocalDate.today()
    Ash.Changeset.force_change_attribute(changeset, :due_on, Date.add(due_on, 7))
  end
end
