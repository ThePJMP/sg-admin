defmodule SgAdmin.Accounts.Changes.StampPhotoConsent do
  @moduledoc """
  Backs `Profile.set_photo_consent` (`design_handoff_asistencia/ETAPA_9.md`
  §9c): stamps `photo_consent_at` the moment consent flips to `true`, clears
  it when consent is withdrawn.
  """
  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.get_attribute(changeset, :photo_consent) do
      true ->
        Ash.Changeset.force_change_attribute(changeset, :photo_consent_at, DateTime.utc_now())

      _ ->
        Ash.Changeset.force_change_attribute(changeset, :photo_consent_at, nil)
    end
  end
end
