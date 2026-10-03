defmodule SgAdmin.FollowUp.Changes.CastCriterionParams do
  @moduledoc """
  Casts and validates `ClosureCriterion.params` against the criterion's
  `kind` (the closed vocabulary, `ETAPA_10.md` §3.3). Forms send everything
  as strings, so integers and lists are coerced; keys the kind doesn't know
  are dropped. Errors land on `:params`.
  """
  use Ash.Resource.Change

  @activity_kinds ~w(call visit message note)

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      kind = Ash.Changeset.get_attribute(changeset, :kind)
      raw = Ash.Changeset.get_attribute(changeset, :params) || %{}

      case cast(kind, stringify(raw)) do
        {:ok, params} ->
          Ash.Changeset.force_change_attribute(changeset, :params, params)

        {:error, message} ->
          Ash.Changeset.add_error(changeset, field: :params, message: message)
      end
    end)
  end

  defp stringify(map), do: Map.new(map, fn {k, v} -> {to_string(k), v} end)

  defp cast(:attendance, raw) do
    with {:ok, count} <- positive_int(raw, "count", true),
         {:ok, weeks} <- positive_int(raw, "weeks", false) do
      {:ok,
       compact(%{"count" => count, "weeks" => weeks, "event_ids" => id_list(raw["event_ids"])})}
    end
  end

  defp cast(:membership, raw) do
    case blank_to_nil(raw["group_type_id"]) do
      nil -> {:error, "elige el tipo de grupo"}
      id -> {:ok, %{"group_type_id" => id, "include_guests?" => truthy?(raw["include_guests?"])}}
    end
  end

  defp cast(:activity_count, raw) do
    kinds =
      raw["kinds"]
      |> List.wrap()
      |> Enum.map(&to_string/1)
      |> Enum.filter(&(&1 in @activity_kinds))

    with {:ok, count} <- positive_int(raw, "count", true) do
      if kinds == [],
        do: {:error, "elige al menos un tipo de contacto"},
        else: {:ok, %{"count" => count, "kinds" => Enum.uniq(kinds)}}
    end
  end

  defp cast(:time_elapsed, raw) do
    with {:ok, days} <- positive_int(raw, "days", true), do: {:ok, %{"days" => days}}
  end

  defp cast(:manual_count, raw) do
    with {:ok, target} <- positive_int(raw, "target", true), do: {:ok, %{"target" => target}}
  end

  defp cast(:manual_check, _raw), do: {:ok, %{}}
  defp cast(_kind, _raw), do: {:error, "tipo de criterio desconocido"}

  defp positive_int(raw, key, required?) do
    case parse_int(raw[key]) do
      nil when required? ->
        {:error, "#{label(key)} es obligatorio y debe ser un número mayor que 0"}

      nil ->
        {:ok, nil}

      n when n >= 1 ->
        {:ok, n}

      _ ->
        {:error, "#{label(key)} debe ser mayor que 0"}
    end
  end

  defp label("count"), do: "la cantidad"
  defp label("weeks"), do: "las semanas"
  defp label("days"), do: "los días"
  defp label("target"), do: "la meta"

  defp parse_int(n) when is_integer(n), do: n

  defp parse_int(s) when is_binary(s) do
    case Integer.parse(String.trim(s)) do
      {n, ""} -> n
      _ -> nil
    end
  end

  defp parse_int(_), do: nil

  defp id_list(nil), do: nil

  defp id_list(ids) do
    ids
    |> List.wrap()
    |> Enum.map(&to_string/1)
    |> Enum.reject(&(&1 == ""))
    |> then(&if(&1 == [], do: nil, else: &1))
  end

  defp blank_to_nil(nil), do: nil
  defp blank_to_nil(s) when is_binary(s), do: if(String.trim(s) == "", do: nil, else: s)
  defp blank_to_nil(other), do: other

  defp truthy?(v), do: v in [true, "true", "on", "1"]

  defp compact(map), do: map |> Enum.reject(fn {_k, v} -> is_nil(v) end) |> Map.new()
end
