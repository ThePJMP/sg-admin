defmodule SgAdminWeb.AdminPeopleHelpers do
  @moduledoc """
  Shared per-row derivation for the admin **Personas** (`AdminPeopleLive`)
  and **Usuarios** (`AdminUsersLive`) tables. Both take a list of a person's
  `Membership`s (with `group: :group_type` loaded) and read the same things
  off it: which group is "primary", which groups the person leads, and
  whether a led group is a container ("red/zona") whose members live in its
  subgroups.

  No hardcoded `GroupType` names — "container" is `settings.shows_nested_members?`
  (see the project's memory on this).
  """

  @leader_roles [:leader, :sub_leader, :coordinator]

  @doc "The membership roles that count as leading a group."
  def leader_roles, do: @leader_roles

  @doc """
  Keeps only active + approved memberships. Callers generally load them
  already filtered; this defends the derivation regardless.
  """
  def active_memberships(memberships) when is_list(memberships) do
    Enum.filter(memberships, &(&1.active == true and &1.approval_status == :approved))
  end

  def active_memberships(_), do: []

  @doc """
  The person's "primary" group: a non-leader membership wins over a leader
  one, then alphabetical by group name. Returns the `Group` struct or `nil`.
  """
  def primary_group(memberships) do
    case active_memberships(memberships) do
      [] ->
        nil

      list ->
        list
        |> Enum.min_by(fn m ->
          {(m.role in @leader_roles && 1) || 0, group_name(m.group)}
        end)
        |> Map.get(:group)
    end
  end

  @doc "The `Group` structs this person leads (active + approved leader memberships)."
  def led_groups(memberships) do
    memberships
    |> active_memberships()
    |> Enum.filter(&(&1.role in @leader_roles))
    |> Enum.map(& &1.group)
    |> Enum.reject(&is_nil/1)
  end

  @doc "A container group's members live in its subgroups, not directly on it."
  def container_group?(nil), do: false

  def container_group?(group) do
    settings = group.group_type && group.group_type.settings
    (settings && settings.shows_nested_members?) || false
  end

  @doc """
  Access pill for the Personas table, from the ficha's linked `User` (may be
  `nil`). `:none` (plain "Sin acceso") when there is no user; otherwise
  `{:role, label}`. Admin authority lives on the `User` (`design_handoff_admin`
  §4).
  """
  def access(nil, _memberships), do: :none
  def access(%{admin: true}, _memberships), do: {:role, "Administrador"}

  def access(_user, memberships) do
    case led_groups(memberships) do
      [] -> {:role, "Con acceso"}
      led -> {:role, (Enum.any?(led, &container_group?/1) && "Líder de red") || "Líder de grupo"}
    end
  end

  @doc """
  Role + scope for the Usuarios table, from the `User`. `{role_label, scope_label}`.
  """
  def role_and_scope(%{admin: true}, _memberships), do: {"Administrador", "Toda la iglesia"}

  def role_and_scope(_user, memberships) do
    case led_groups(memberships) do
      [] ->
        {"Sin rol", "—"}

      led ->
        role = (Enum.any?(led, &container_group?/1) && "Líder de red") || "Líder de grupo"
        {role, led |> Enum.map(& &1.name) |> scope_label()}
    end
  end

  defp scope_label([one]), do: one
  defp scope_label([a, b]), do: "#{a} y #{b}"
  defp scope_label([a | rest]), do: "#{a} y #{length(rest)} más"
  defp scope_label([]), do: "—"

  defp group_name(%{name: name}), do: name
  defp group_name(_), do: ""
end
