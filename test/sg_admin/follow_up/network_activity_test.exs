defmodule SgAdmin.FollowUp.NetworkActivityTest do
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.FollowUp.{Activity, NetworkActivity}
  alias SgAdmin.Groups.Group

  defp log!(actor, attrs) do
    Activity
    |> Ash.Changeset.for_create(:log, Map.merge(%{kind: :note, body: "Nota"}, attrs),
      actor: actor
    )
    |> Ash.create!()
  end

  test "supervisor sees leader activity; a sibling leader does not; birthdays in range" do
    admin = admin_actor()
    org = create_organization!(admin)
    north = create_group!(admin, "Norte", org.id)
    a = Ash.Seed.seed!(Group, %{name: "A", organization_id: org.id, parent_id: north.id})
    b = Ash.Seed.seed!(Group, %{name: "B", organization_id: org.id, parent_id: north.id})
    {boss, _} = leader_of!(admin, north, "Boss")
    {leader_a, leader_a_profile} = leader_of!(admin, a, "Lider A")
    {sibling, _} = leader_of!(admin, b, "Lider B")

    today = SgAdmin.LocalDate.today()

    member =
      Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{
        name: "Ana",
        date_of_birth: Date.add(today, 3) |> Map.put(:year, 1990)
      })

    add_member!(admin, a, member)
    log!(leader_a, %{profile_id: member.id, body: "Visita"})

    assert %{} = last = NetworkActivity.last_activity(boss, [leader_a_profile.id], today)
    assert last[leader_a_profile.id] == today
    assert NetworkActivity.last_activity(sibling, [leader_a_profile.id], today) == %{}
    assert [{%{name: "Ana"}, _}] = NetworkActivity.birthdays(boss, today)
    assert NetworkActivity.birthdays(sibling, today) == []
  end

  test "next_birthday" do
    today = ~D[2026-11-07]
    assert NetworkActivity.next_birthday(~D[1990-11-07], today) == ~D[2026-11-07]
    assert NetworkActivity.next_birthday(~D[1990-11-06], today) == ~D[2027-11-06]
    assert NetworkActivity.next_birthday(~D[1992-02-29], today) == ~D[2027-02-28]
  end
end
