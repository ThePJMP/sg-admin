defmodule SgAdminWeb.ContactLinksTest do
  @moduledoc """
  `wa.me` link building for WhatsApp click-to-chat
  (`design_handoff_asistencia` ETAPA_9.md §5d).
  """
  use ExUnit.Case, async: true

  alias SgAdminWeb.ContactLinks

  test "interpolates placeholders and URL-encodes the text" do
    link =
      ContactLinks.whatsapp("+525551234567", :first_contact, %{
        name: "Ana",
        leader: "Pablo",
        group: "Los Olivos"
      })

    assert link =~ "https://wa.me/525551234567?text="
    assert link =~ "Ana"
    assert link =~ "Pablo"
    assert link =~ "Los+Olivos"
  end

  test "strips non-digit characters from the phone" do
    link = ContactLinks.whatsapp("+52 555 123 4567", :invite, %{name: "Ana", group: "G"})
    assert String.starts_with?(link, "https://wa.me/525551234567?text=")
  end

  test "leaves an unmatched placeholder as-is instead of crashing" do
    link = ContactLinks.whatsapp("+525551234567", :follow_up, %{name: "Ana"})
    assert link =~ "%7Bleader%7D" or link =~ "{leader}"
  end

  test "template/1 returns the raw, uninterpolated body" do
    assert ContactLinks.template(:invite) =~ "{name}"
  end
end
