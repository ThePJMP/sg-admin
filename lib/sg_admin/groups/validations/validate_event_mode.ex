defmodule SgAdmin.Groups.Validations.ValidateEventMode do
  @moduledoc """
  An `Event` is either recurring (`weekday` set, no `date`/`time`) or
  one-off (`date` set, no `weekday`) — never both, never neither.
  """
  use Ash.Resource.Validation

  @impl true
  def atomic(_changeset, _opts, _context) do
    {:not_atomic, "requires reading unmodified attributes off the changeset data"}
  end

  @impl true
  def validate(changeset, _opts, _context) do
    is_recurring? =
      case Ash.Changeset.get_attribute(changeset, :is_recurring?) do
        nil -> Ash.Changeset.get_data(changeset, :is_recurring?)
        value -> value
      end

    weekday =
      Ash.Changeset.get_attribute(changeset, :weekday) ||
        Ash.Changeset.get_data(changeset, :weekday)

    date =
      Ash.Changeset.get_attribute(changeset, :date) ||
        Ash.Changeset.get_data(changeset, :date)

    case {is_recurring?, weekday, date} do
      {true, weekday, nil} when not is_nil(weekday) ->
        :ok

      {true, _weekday, date} when not is_nil(date) ->
        {:error, field: :date, message: "un evento recurrente no debe tener fecha"}

      {true, nil, _date} ->
        {:error,
         field: :weekday, message: "un evento recurrente debe declarar un día de la semana"}

      {false, nil, date} when not is_nil(date) ->
        :ok

      {false, weekday, _date} when not is_nil(weekday) ->
        {:error, field: :weekday, message: "un evento único no debe tener día de la semana"}

      {false, _weekday, nil} ->
        {:error, field: :date, message: "un evento único debe declarar una fecha"}
    end
  end
end
