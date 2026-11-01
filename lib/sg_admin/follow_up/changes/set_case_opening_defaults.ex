defmodule SgAdmin.FollowUp.Changes.SetCaseOpeningDefaults do
  @moduledoc """
  Backs `FollowUpCase.open_case`: `opened_at` defaults to now (the capture
  form may backdate it to the Sunday of the decision), `opened_by` is the
  actor's profile, and the case starts in the `:initial` stage of its
  track — a track with no stages can't take cases.
  """
  use Ash.Resource.Change

  alias SgAdmin.Accounts.Checks.ActorProfile

  @impl true
  def change(changeset, _opts, context) do
    changeset
    |> default_opened_at()
    |> stamp_opened_by(context.actor)
    |> Ash.Changeset.before_action(&put_initial_stage/1)
  end

  defp default_opened_at(changeset) do
    case Ash.Changeset.get_attribute(changeset, :opened_at) do
      nil -> Ash.Changeset.force_change_attribute(changeset, :opened_at, DateTime.utc_now())
      _ -> changeset
    end
  end

  defp stamp_opened_by(changeset, actor) do
    case ActorProfile.id(actor) do
      nil -> changeset
      profile_id -> Ash.Changeset.force_change_attribute(changeset, :opened_by_id, profile_id)
    end
  end

  defp put_initial_stage(changeset) do
    track_id = Ash.Changeset.get_attribute(changeset, :track_id)

    case SgAdmin.FollowUp.list_track_stages!(track_id, authorize?: false) do
      [] ->
        Ash.Changeset.add_error(changeset,
          field: :track_id,
          message: "la ruta no tiene etapas activas"
        )

      stages ->
        initial = SgAdmin.FollowUp.ConsolidationStage.initial(stages)
        Ash.Changeset.force_change_attribute(changeset, :stage_id, initial.id)
    end
  end
end
