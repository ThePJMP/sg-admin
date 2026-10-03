defmodule SgAdmin.FollowUp.Checks.ActorCreatedActivity do
  @moduledoc """
  True when the actor's `Profile` is the `created_by` of the `Activity`
  being destroyed. `Activity.destroy` is author-or-admin only — no
  recursive group management grants it, unlike create/update
  (`design_handoff_asistencia/ETAPA_8.md` §2, "destroy -> autor... o
  admin. Nada más.").
  """
  use Ash.Policy.SimpleCheck

  alias SgAdmin.Accounts.Checks.ActorProfile

  def describe(_opts), do: "actor created this activity"

  def match?(actor, %{subject: %Ash.Changeset{} = changeset}, _opts) do
    with profile_id when not is_nil(profile_id) <- ActorProfile.id(actor) do
      (Ash.Changeset.get_data(changeset, :created_by_id) ||
         Ash.Changeset.get_attribute(changeset, :created_by_id)) == profile_id
    else
      _ -> false
    end
  end

  def match?(_actor, _context, _opts), do: false
end
