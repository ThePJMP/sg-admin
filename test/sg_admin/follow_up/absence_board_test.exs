defmodule SgAdmin.FollowUp.AbsenceBoardTest do
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.FollowUp.AbsenceBoard

  defp row(id), do: %{profile: %{id: id}, level: :disconnecting}

  test "classifies each person once and counts by state" do
    engine = %{
      alerts: [row("a"), row("b"), row("c")],
      followups: [row("d"), row("e"), row("f")],
      no_data: [%{profile: %{id: "g"}}, %{profile: %{id: "g"}}]
    }

    cases = %{"b" => %{owner: %{id: "o"}}, "e" => %{owner: nil}}
    contacted = %{"c" => :activity, "f" => :activity, "b" => :activity}
    owners = %{"a" => %{id: "p"}}

    %{rows: rows, counts: counts} = AbsenceBoard.classify(engine, cases, contacted, owners)
    states = Map.new(rows, &{&1.profile.id, &1.state})

    assert states == %{
             "a" => :needs_contact,
             "b" => :in_case,
             "c" => :contacted,
             "d" => :leader_logging,
             "e" => :in_case
           }

    assert counts == %{needs_contact: 1, in_case: 2, contacted: 1, leader_logging: 1, no_data: 1}
    assert Enum.find(rows, &(&1.profile.id == "a")).owner == %{id: "p"}
    assert Enum.find(rows, &(&1.profile.id == "b")).owner == %{id: "o"}
  end

  test "without_open_cases drops people who already have an absence case" do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    %{track: track} = track!(admin, group.organization_id)
    SgAdmin.FollowUp.set_absence_followup!(track, actor: admin)
    ana = Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Ana"})
    beto = Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Beto"})
    open_case!(admin, track, ana, %{})

    rows = [%{profile: ana}, %{profile: beto}]

    assert [%{profile: %{name: "Beto"}}] = AbsenceBoard.without_open_cases(rows, admin)
  end
end
