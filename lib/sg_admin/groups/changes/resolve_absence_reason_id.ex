defmodule SgAdmin.Groups.Changes.ResolveAbsenceReasonId do
  @moduledoc """
  Transición de la Etapa 8 (PLAN.md): mientras el flujo de captura todavía
  manda el enum `absence_reason` (`:illness`, `:travel`, …), este change
  traduce ese átomo al `absence_reason_id` del motivo equivalente de la
  organización de la reunión, para que el motor de alertas y los reportes —
  que ya leen la relación — vean el motivo.

  Se retira en el segundo commit de la etapa, cuando la captura pasa a
  mandar `absence_reason_id` directamente y se borra la columna del átomo.
  """
  use Ash.Resource.Change

  require Ash.Query

  alias SgAdmin.Groups.{AbsenceReason, Meeting}

  @names %{
    illness: "Enfermedad",
    travel: "Viaje",
    work_or_study: "Trabajo o estudio",
    family: "Familia",
    other: "Otro"
  }

  @impl true
  def change(changeset, _opts, _context) do
    atom = Ash.Changeset.get_attribute(changeset, :absence_reason)
    given_id = Ash.Changeset.get_attribute(changeset, :absence_reason_id)

    cond do
      is_nil(atom) and changed?(changeset, :absence_reason) ->
        # reason cleared
        Ash.Changeset.force_change_attribute(changeset, :absence_reason_id, nil)

      not is_nil(atom) and is_nil(given_id) ->
        force_resolve(changeset, atom)

      true ->
        changeset
    end
  end

  defp changed?(changeset, field) do
    Map.has_key?(changeset.attributes, field) or field in changeset.atomics
  end

  defp force_resolve(changeset, atom) do
    with name when is_binary(name) <- Map.get(@names, atom),
         org_id when not is_nil(org_id) <- meeting_org_id(changeset),
         %AbsenceReason{id: id} <- lookup(org_id, name) do
      Ash.Changeset.force_change_attribute(changeset, :absence_reason_id, id)
    else
      _ -> changeset
    end
  end

  defp meeting_org_id(changeset) do
    meeting_id = changeset.data.meeting_id

    case Ash.get(Meeting, meeting_id, authorize?: false, load: [:group]) do
      {:ok, %{organization_id: org_id}} when not is_nil(org_id) -> org_id
      {:ok, %{group: %{organization_id: org_id}}} -> org_id
      _ -> nil
    end
  end

  defp lookup(org_id, name) do
    AbsenceReason
    |> Ash.Query.filter(organization_id == ^org_id and name == ^name)
    |> Ash.read_one(authorize?: false)
    |> case do
      {:ok, reason} -> reason
      _ -> nil
    end
  end
end
