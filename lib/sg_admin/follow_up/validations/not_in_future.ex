defmodule SgAdmin.FollowUp.Validations.NotInFuture do
  @moduledoc """
  `occurred_on` records something that already happened (a call, a visit), so
  it can be today or earlier, never later. Planning ahead is what a task with
  `due_on` is for.
  """
  use Ash.Resource.Validation

  @impl true
  def atomic(_changeset, _opts, _context), do: :ok

  @impl true
  def validate(changeset, _opts, _context) do
    case Ash.Changeset.get_attribute(changeset, :occurred_on) do
      %Date{} = date ->
        if Date.after?(date, SgAdmin.LocalDate.today()) do
          {:error, field: :occurred_on, message: "no puede ser una fecha futura"}
        else
          :ok
        end

      _ ->
        :ok
    end
  end
end
