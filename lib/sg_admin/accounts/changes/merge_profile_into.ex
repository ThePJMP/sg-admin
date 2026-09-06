defmodule SgAdmin.Accounts.Changes.MergeProfileInto do
  @moduledoc """
  Moves every trace of the source `Profile` onto the target during a
  duplicate merge (`design_handoff_admin` §6, PLAN.md Etapa 11): attendances,
  memberships, church-office grants, notes and contact logs. Collisions —
  both fichas marked at the same `Meeting`, both in the same `Group`, both
  holding the same `Title` at the same scope — are resolved by dropping the
  source row and keeping the target's. Runs inside `merge_into`'s
  transaction, before the source is archived.

  Authored-by back-references (`marked_by`, `author_profile`) are left as
  they are: they record who *did* something, not who it was about.
  """
  use Ash.Resource.Change

  require Ash.Query

  alias SgAdmin.Accounts.ProfileNote
  alias SgAdmin.Groups.{Attendance, AttendanceContact, Membership, ProfileTitle}

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      source_id = changeset.data.id
      target_id = Ash.Changeset.get_argument(changeset, :target_id)

      merge_with_collision(Attendance, source_id, target_id, & &1.meeting_id)
      merge_with_collision(Membership, source_id, target_id, & &1.group_id)
      merge_with_collision(ProfileTitle, source_id, target_id, &{&1.title_id, &1.scope_group_id})
      reassign_all(ProfileNote, source_id, target_id)
      reassign_all(AttendanceContact, source_id, target_id)

      changeset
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
