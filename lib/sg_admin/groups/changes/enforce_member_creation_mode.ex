defmodule SgAdmin.Groups.Changes.EnforceMemberCreationMode do
  @moduledoc """
  Restricts direct `Membership` creation according to the target group's
  `GroupType.settings.member_creation_mode`, but only when the actor leads
  the group *itself*. A leader of an ancestor group (or an actor with no
  profile at all — admin, seeds) always creates memberships as `:approved`,
  same as before this setting existed: ancestor leadership already grants
  full management of descendant groups elsewhere in this domain, see
  `SgAdmin.Groups.Checks.ActorManagesGroupRecursively`.

  - `:direct` (default) — no restriction, membership is `:approved`.
  - `:requires_approval` — the group's own leader creates a `:pending`
    membership instead, requiring an ancestor's leader to `:approve` or
    `:reject` it.
  - `:disabled` — the group's own leader cannot create memberships at all.

  Also backs `:convert_to_member` (an update, not a create): resolves
  `group_id` off the changeset's data when it isn't itself being changed,
  and skips entirely when the row is (still) a `:guest` — a guest is never
  subject to this mode, see `Membership`'s moduledoc.
  """
  use Ash.Resource.Change

  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.Groups.Checks.ActorManagesGroupRecursively

  @roles [:leader, :sub_leader, :coordinator]

  @impl true
  def change(changeset, _opts, context) do
    group_id =
      Ash.Changeset.get_attribute(changeset, :group_id) ||
        Ash.Changeset.get_data(changeset, :group_id)

    profile_id = ActorProfile.id(context.actor)

    kind =
      Ash.Changeset.get_attribute(changeset, :kind) || Ash.Changeset.get_data(changeset, :kind)

    cond do
      kind == :guest ->
        Ash.Changeset.force_change_attribute(changeset, :role, :member)

      profile_id && ActorManagesGroupRecursively.relation(group_id, profile_id, @roles) == :self ->
        apply_mode(changeset, group_id)

      true ->
        changeset
    end
  end

  defp apply_mode(changeset, group_id) do
    case member_creation_mode(group_id) do
      :requires_approval ->
        Ash.Changeset.force_change_attribute(changeset, :approval_status, :pending)

      :disabled ->
        Ash.Changeset.add_error(changeset,
          field: :group_id,
          message: "el líder de este grupo no puede agregar miembros directamente"
        )

      _direct ->
        changeset
    end
  end

  defp member_creation_mode(group_id) do
    case Ash.get(SgAdmin.Groups.Group, group_id, authorize?: false, load: [:group_type]) do
      {:ok, %{group_type: %{settings: %{member_creation_mode: mode}}}} -> mode
      _ -> :direct
    end
  end
end
