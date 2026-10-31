defmodule SgAdminWeb.RoleLabels do
  @moduledoc """
  Display labels for `Membership.role`, honoring per-`GroupType` overrides.
  """

  @default_role_labels %{
    member: "Miembro",
    leader: "Líder",
    coordinator: "Coordinador"
  }

  @doc """
  Resolves the display label for a `Membership.role`, honoring a
  per-`GroupType` override (`GroupTypeSettings.member_label` etc.) when
  `settings` provides a non-blank one, falling back to the generic Spanish
  label otherwise. `settings` may be `nil`.

  ## Examples

      role_label(group.group_type.settings, membership.role)
  """
  def role_label(settings, role) do
    custom_role_label(settings, role) || Map.get(@default_role_labels, role, to_string(role))
  end

  @doc """
  What to call one person: their own `Membership.label` if set, else the
  per-`GroupType` / generic name of their role.
  """
  def membership_label(settings, %{label: label, role: role}) do
    presence(label) || role_label(settings, role)
  end

  defp custom_role_label(nil, _role), do: nil
  defp custom_role_label(settings, :member), do: presence(settings.member_label)
  defp custom_role_label(settings, :leader), do: presence(settings.leader_label)
  defp custom_role_label(settings, :coordinator), do: presence(settings.coordinator_label)
  defp custom_role_label(_settings, _role), do: nil

  defp presence(nil), do: nil
  defp presence(""), do: nil
  defp presence(value), do: value

  @doc """
  Pulls the `GroupTypeSettings` for a `Membership`'s group out of an already
  `group: :group_type`-loaded membership, or `nil` if not loaded/absent.
  """
  def membership_role_settings(%{group: %{group_type: %{settings: settings}}}), do: settings
  def membership_role_settings(_membership), do: nil
end
