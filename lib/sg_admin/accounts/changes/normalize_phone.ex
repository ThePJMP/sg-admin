defmodule SgAdmin.Accounts.Changes.NormalizePhone do
  @moduledoc """
  Normalizes `Profile.phone` to E.164 so `wa.me` links work
  (`design_handoff_asistencia` ETAPA_9.md §3/9b). A number already starting
  with `+` is left untouched; a local number gets the `default_country_code`
  argument prepended (`"+52"` when the caller doesn't say). Accounts doesn't
  know about organizations: callers that do (`Groups.default_country_code/1`)
  pass the prefix in.
  """
  use Ash.Resource.Change

  @fallback_country_code "+52"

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

  defp normalize(changeset, "+" <> _ = phone),
    do: Ash.Changeset.force_change_attribute(changeset, :phone, phone)

  defp normalize(changeset, digits) do
    code = Ash.Changeset.get_argument(changeset, :default_country_code) || @fallback_country_code
    normalized = code <> String.replace(digits, ~r/[^0-9]/, "")
    Ash.Changeset.force_change_attribute(changeset, :phone, normalized)
  end
end
