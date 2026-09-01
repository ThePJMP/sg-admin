defmodule SgAdmin.Groups.Validations.SinglePresenceEvent do
  @moduledoc """
  At most one active `Event` may carry `defines_presence? == true` for a
  given `reporting_group_type_id` within one organization. That event's
  average is the group's headline attendance figure and orders the "events
  this group reports to" view — there can only be one headline.

  Scope is resolved per event: an organization-scoped event contributes its
  `organization_id`; a group-scoped one, its group's organization. So a
  group-scoped "Culto" and an org-wide "Reunión de grupos" can't both claim
  presence for the same `GroupType` in the same church.

  `defines_presence?` also requires a `reporting_group_type_id` — presence
  is defined for a *type* of group, not for a title grant.

  This is **not** the alerts mechanism (see `PLAN.md` Etapa 5): a member who
  stopped coming to a non-presence event still triggers an alert.
  """
  use Ash.Resource.Validation

  require Ash.Query

  alias SgAdmin.Groups.{Event, Group}

  @impl true
  def atomic(_changeset, _opts, _context) do
    {:not_atomic, "requires reading sibling events from the database"}
  end

  @impl true
  def validate(changeset, _opts, _context) do
    if current(changeset, :defines_presence?) do
      check(changeset)
    else
      :ok
    end
  end

  defp check(changeset) do
    group_type_id = current(changeset, :reporting_group_type_id)

    cond do
      is_nil(group_type_id) ->
        {:error,
         field: :defines_presence?,
         message: "un evento que define presencia debe declarar un tipo de grupo"}

      is_nil(organization_id(changeset)) ->
        :ok

      true ->
        validate_no_other(changeset, group_type_id, organization_id(changeset))
    end
  end

  defp validate_no_other(changeset, group_type_id, organization_id) do
    self_id = Ash.Changeset.get_data(changeset, :id)

    Event
    |> Ash.Query.filter(
      reporting_group_type_id == ^group_type_id and defines_presence? == true and
        is_nil(archived_at) and
        (organization_id == ^organization_id or group.organization_id == ^organization_id)
    )
    |> then(fn query ->
      if self_id, do: Ash.Query.filter(query, id != ^self_id), else: query
    end)
    |> Ash.exists?(authorize?: false)
    |> case do
      true ->
        {:error,
         field: :defines_presence?,
         message: "ya hay un evento que define presencia para este tipo de grupo"}

      false ->
        :ok
    end
  end

  defp organization_id(changeset) do
    case current(changeset, :organization_id) do
      nil -> group_organization_id(current(changeset, :group_id))
      organization_id -> organization_id
    end
  end

  defp group_organization_id(nil), do: nil

  defp group_organization_id(group_id) do
    case Ash.get(Group, group_id, authorize?: false) do
      {:ok, %Group{organization_id: organization_id}} -> organization_id
      _ -> nil
    end
  end

  defp current(changeset, key) do
    case Ash.Changeset.get_attribute(changeset, key) do
      nil -> Ash.Changeset.get_data(changeset, key)
      value -> value
    end
  end
end
