defmodule SgAdmin.ProfileMerge do
  @moduledoc """
  Duplicate merge (`design_handoff_admin` §6, PLAN.md Etapa 11): moves every
  trace of the source `Profile` onto the target — attendances, memberships,
  church-office grants, activities (notes/contacts/tasks) and follow-up cases
  (`ETAPA_10.md` §9) — and archives the source with its trail intact.

  Lives outside `SgAdmin.Accounts` because the history it moves belongs to
  `SgAdmin.Groups` and `SgAdmin.FollowUp`. `Accounts.merge_profile_into/3` only
  validates (admin, no linked `User` on either ficha) and archives; always
  merge through `run/3`, which does both in one transaction.

  Collisions — both fichas marked at the same `Meeting`, both in the same
  `Group`, both holding the same `Title` at the same scope — are resolved by
  dropping the source row and keeping the target's.

  Authored-by back-references (`marked_by`, `author_profile`) are left as
  they are: they record who *did* something, not who it was about.
  """
  require Ash.Query

  alias SgAdmin.Accounts
  alias SgAdmin.FollowUp.{Activity, FollowUpCase}
  alias SgAdmin.Groups.{Attendance, Membership, ProfileTitle}

  @doc """
  Merges `source` (a `Profile`) into the profile `target_id`. Takes the usual
  Ash options (`:actor`). Returns `{:ok, archived_source}` or `{:error, error}`;
  on error nothing is changed.
  """
  def run(source, target_id, opts \\ []) do
    Ash.transact(Accounts.Profile, fn ->
      with {:ok, archived} <- Accounts.merge_profile_into(source, target_id, opts) do
        move_history(source.id, target_id)
        archived
      end
    end)
  end

  defp move_history(source_id, target_id) do
    merge_with_collision(Attendance, source_id, target_id, & &1.meeting_id)
    merge_with_collision(Membership, source_id, target_id, & &1.group_id)
    merge_with_collision(ProfileTitle, source_id, target_id, &{&1.title_id, &1.scope_group_id})
    reassign_all(Activity, source_id, target_id)
    merge_cases(source_id, target_id)
    :ok
  end

  # A person has at most one *open* case per track. When both fichas have
  # one in the same track the source's is dropped (the target's wins, same
  # rule as the other collisions); everything else follows the target, and
  # cases the source *owned* pass to the target too.
  defp merge_cases(source_id, target_id) do
    open_tracks =
      FollowUpCase
      |> Ash.Query.filter(profile_id == ^target_id and status != :closed)
      |> Ash.read!(authorize?: false)
      |> MapSet.new(& &1.track_id)

    FollowUpCase
    |> Ash.Query.filter(profile_id == ^source_id)
    |> Ash.read!(authorize?: false)
    |> Enum.each(fn follow_up ->
      if follow_up.status != :closed and MapSet.member?(open_tracks, follow_up.track_id) do
        Ash.destroy!(follow_up, authorize?: false)
      else
        follow_up
        |> Ash.Changeset.for_update(:reassign_to, %{profile_id: target_id}, authorize?: false)
        |> Ash.update!()
      end
    end)

    FollowUpCase
    |> Ash.Query.filter(owner_id == ^source_id)
    |> Ash.read!(authorize?: false)
    |> Enum.each(fn follow_up ->
      follow_up
      |> Ash.Changeset.for_update(:reassign_owner_to, %{owner_id: target_id}, authorize?: false)
      |> Ash.update!()
    end)
  end

  # Repoint the source's rows to the target, except where the target already
  # has a row with the same conflict key — those the source loses.
  defp merge_with_collision(resource, source_id, target_id, key_fun) do
    taken =
      resource
      |> Ash.Query.filter(profile_id == ^target_id)
      |> Ash.read!(authorize?: false)
      |> MapSet.new(key_fun)

    resource
    |> Ash.Query.filter(profile_id == ^source_id)
    |> Ash.read!(authorize?: false)
    |> Enum.each(fn row ->
      if MapSet.member?(taken, key_fun.(row)) do
        Ash.destroy!(row, authorize?: false)
      else
        reassign!(row, target_id)
      end
    end)
  end

  defp reassign_all(resource, source_id, target_id) do
    resource
    |> Ash.Query.filter(profile_id == ^source_id)
    |> Ash.read!(authorize?: false)
    |> Enum.each(&reassign!(&1, target_id))
  end

  defp reassign!(record, target_id) do
    record
    |> Ash.Changeset.for_update(:reassign_to, %{profile_id: target_id}, authorize?: false)
    |> Ash.update!()
  end
end
