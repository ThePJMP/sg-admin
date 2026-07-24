defmodule SgAdmin.Groups.Validations.HasReportingSource do
  @moduledoc """
  An `EventSchedule` must declare at least one attendance source: a
  `reporting_group_type_id` (every descendant group of that type) and/or a
  `reporting_title_id` (every profile holding that title at
  `reporting_title_scope_group_id`) — otherwise its generated `Meeting`s
  would never get any attendance rows attached automatically.
  """
  use Ash.Resource.Validation

  @impl true
  def atomic(_changeset, _opts, _context) do
    {:not_atomic, "requires reading unmodified attributes off the changeset data"}
  end

  @impl true
  def validate(changeset, _opts, _context) do
    group_type_id =
      Ash.Changeset.get_attribute(changeset, :reporting_group_type_id) ||
        Ash.Changeset.get_data(changeset, :reporting_group_type_id)

    title_id =
      Ash.Changeset.get_attribute(changeset, :reporting_title_id) ||
        Ash.Changeset.get_data(changeset, :reporting_title_id)

    case {group_type_id, title_id} do
      {nil, nil} ->
        {:error,
         field: :reporting_group_type_id,
         message: "debe especificar un tipo de grupo o un cargo a convocar"}

      _ ->
        :ok
    end
  end
end
