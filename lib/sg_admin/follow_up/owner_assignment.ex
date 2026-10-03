defmodule SgAdmin.FollowUp.OwnerAssignment do
  @moduledoc """
  Assigns or clears a person's follow-up owner on their `Profile`
  (`design_handoff_asistencia` ETAPA_9.md §2/§7).

  `Accounts.Profile.assign_follow_up_owner` only authorizes and writes the
  attribute; the follow-up rules around it live here, in the domain that owns
  them:

    * while the person has an open `FollowUpCase` the owner lives on the case
      and is reassigned there (`FollowUpCase.assign_owner`) — writing it on the
      profile would let the two drift apart (`ETAPA_10.md` §2);
    * the owner must be the actor themselves or someone the actor manages
      (`nil`, to remove the owner, is always valid; no actor skips the check);
    * a real change logs an `Activity{kind: :handoff}` on the profile.
  """
  require Ash.Query

  alias SgAdmin.Accounts
  alias SgAdmin.Accounts.Checks.ActorProfile
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.FollowUpCase
  alias SgAdmin.Groups.Checks.ActorManagesMembershipGroup
  alias SgAdmin.Groups.Membership

  @doc """
  Sets `profile`'s follow-up owner to the profile `owner_id` (or clears it).
  Takes the usual Ash options (`:actor`, `:authorize?`). Returns
  `{:ok, profile}` or `{:error, error}`; on error nothing is written or logged.
  """
  def assign(profile, owner_id, opts \\ []) do
    actor = Keyword.get(opts, :actor)

    Ash.transact(Accounts.Profile, fn ->
      changeset =
        profile
        |> Ash.Changeset.for_update(
          :assign_follow_up_owner,
          %{follow_up_owner_id: owner_id},
          opts
        )
        |> ensure_no_open_case(profile.id)
        |> ensure_owner_in_scope(owner_id, actor)

      with {:ok, updated} <- Ash.update(changeset) do
        if profile.follow_up_owner_id != updated.follow_up_owner_id do
          log_handoff(profile, updated, actor)
        end

        updated
      end
    end)
  end

  defp ensure_no_open_case(changeset, profile_id) do
    open? =
      FollowUpCase
      |> Ash.Query.filter(profile_id == ^profile_id and status != :closed)
      |> Ash.exists?(authorize?: false)

    if open? do
      Ash.Changeset.add_error(changeset,
        field: :follow_up_owner_id,
        message: "la persona tiene un caso de seguimiento abierto; reasígnalo desde el caso"
      )
    else
      changeset
    end
  end

  defp ensure_owner_in_scope(changeset, nil, _actor), do: changeset
  defp ensure_owner_in_scope(changeset, _owner_id, nil), do: changeset

  defp ensure_owner_in_scope(changeset, owner_id, actor) do
    actor_profile_id = ActorProfile.id(actor)

    if owner_id == actor_profile_id or manages?(actor_profile_id, owner_id) do
      changeset
    else
      Ash.Changeset.add_error(changeset,
        field: :follow_up_owner_id,
        message: "solo puedes asignar como responsable a ti mismo o a alguien que gestionas"
      )
    end
  end

  defp manages?(nil, _owner_id), do: false

  defp manages?(actor_profile_id, owner_id) do
    managed_group_ids = ActorManagesMembershipGroup.managed_group_ids(actor_profile_id)

    Membership
    |> Ash.Query.filter(
      profile_id == ^owner_id and active == true and approval_status == :approved and
        group_id in ^managed_group_ids
    )
    |> Ash.exists?(authorize?: false)
  end

  defp log_handoff(previous, updated, actor) do
    body =
      "Responsable de seguimiento: #{owner_name(previous.follow_up_owner_id)} → " <>
        owner_name(updated.follow_up_owner_id)

    FollowUp.log_handoff!(%{body: body, profile_id: updated.id}, actor: actor, authorize?: false)
  end

  defp owner_name(nil), do: "sin asignar"

  defp owner_name(profile_id) do
    case Accounts.get_profile(profile_id, authorize?: false) do
      {:ok, profile} -> profile.name
      {:error, _} -> "sin asignar"
    end
  end
end
