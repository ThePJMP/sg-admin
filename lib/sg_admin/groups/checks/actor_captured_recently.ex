defmodule SgAdmin.Groups.Checks.ActorCapturedRecently do
  @moduledoc """
  SimpleCheck for `FollowUpCase.undo_capture` (`ETAPA_10.md` §6a): the actor
  opened this case themself, less than `@window_minutes` ago. Reads
  `inserted_at`, not `opened_at` — the capture form may backdate the
  decision to last Sunday.
  """
  use Ash.Policy.SimpleCheck

  alias SgAdmin.Accounts.Checks.ActorProfile

  @window_minutes 30

  def describe(_opts), do: "actor opened this case less than #{@window_minutes} minutes ago"

  def match?(actor, %{subject: %Ash.Changeset{data: case}}, _opts) do
    with profile_id when not is_nil(profile_id) <- ActorProfile.id(actor) do
      case.opened_by_id == profile_id and
        DateTime.diff(DateTime.utc_now(), case.inserted_at, :minute) < @window_minutes
    else
      _ -> false
    end
  end

  def match?(_actor, _context, _opts), do: false

  @doc "The undo window, for the UI."
  def window_minutes, do: @window_minutes
end
