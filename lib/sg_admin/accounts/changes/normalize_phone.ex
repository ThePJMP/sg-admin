defmodule SgAdmin.Accounts.Changes.NormalizePhone do
  @moduledoc """
  Normalizes `Profile.phone` to E.164 so `wa.me` links work
  (`design_handoff_asistencia` ETAPA_9.md §3/9b). A number already starting
  with `+` is left untouched; a local number gets the organization's
  `default_country_code` prepended. For `create_public_signup` the
  organization comes from the token's `group_id` argument; every other
  action (admin/leader-driven, no group in context) falls back to the
  first `Organization` — fine while there's a single one.
  """
  use Ash.Resource.Change

  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      case Ash.Changeset.get_attribute(changeset, :phone) do
        phone when is_binary(phone) ->
          normalize(changeset, String.trim(phone))

        _ ->
          changeset
      end
    end)
  end

  defp normalize(changeset, ""), do: changeset
  defp normalize(changeset, "+" <> _ = phone), do: Ash.Changeset.force_change_attribute(changeset, :phone, phone)

  defp normalize(changeset, digits) do
    normalized = default_country_code(changeset) <> String.replace(digits, ~r/[^0-9]/, "")
    Ash.Changeset.force_change_attribute(changeset, :phone, normalized)
  end

  defp default_country_code(changeset) do
    organization =
      case Ash.Changeset.get_argument(changeset, :group_id) do
        nil -> SgAdmin.Groups.list_organizations!(authorize?: false) |> List.first()
        group_id -> group_organization(group_id)
      end

    case organization do
      %{default_country_code: code} when is_binary(code) -> code
      _ -> "+52"
    end
  end

  defp group_organization(group_id) do
    case Ash.get(SgAdmin.Groups.Group, group_id, authorize?: false, load: [:organization]) do
      {:ok, group} -> group.organization
      _ -> nil
    end
  end
end
