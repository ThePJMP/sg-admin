defmodule SgAdmin.Groups.Validations.HasReportingSource do
  @moduledoc """
  When an `Event` tracks attendance (`tracks_attendance? == true`), it must
  declare at least one attendance source: a `reporting_group_type_id`
  (every descendant group of that type) and/or a `reporting_title_id`
  (every profile holding that title at `reporting_title_scope_group_id`) —
  otherwise its generated `Meeting`s would never get any attendance rows
  attached automatically. Events that don't track attendance are exempt —
  they're purely informational and never generate a `Meeting`.
  """
  use Ash.Resource.Validation

  @impl true
  def atomic(_changeset, _opts, _context) do
    {:not_atomic, "requires reading unmodified attributes off the changeset data"}
  end

  @impl true
  def validate(changeset, _opts, _context) do
    tracks_attendance? =
      Ash.Changeset.get_attribute(changeset, :tracks_attendance?)

    tracks_attendance? =
      if is_nil(tracks_attendance?) do
        Ash.Changeset.get_data(changeset, :tracks_attendance?) || false
      else
        tracks_attendance?
      end

    group_type_id =
      Ash.Changeset.get_attribute(changeset, :reporting_group_type_id) ||
        Ash.Changeset.get_data(changeset, :reporting_group_type_id)

    title_id =
      Ash.Changeset.get_attribute(changeset, :reporting_title_id) ||
        Ash.Changeset.get_data(changeset, :reporting_title_id)

    case {tracks_attendance?, group_type_id, title_id} do
      {true, nil, nil} ->
        {:error,
         field: :reporting_group_type_id,
         message: "debe especificar un tipo de grupo o un cargo a convocar"}

      _ ->
        :ok
    end
  end
end
