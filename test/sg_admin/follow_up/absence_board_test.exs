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

  test "a contact stops silencing the alert once the person misses again after it" do
    engine = %{
      alerts: [
        Map.put(row("a"), :last_absence_on, ~D[2026-11-02]),
        Map.put(row("b"), :last_absence_on, ~D[2026-11-02])
      ],
      followups: [],
      no_data: []
    }

    contacted = %{"a" => %{occurred_on: ~D[2026-11-03]}, "b" => %{occurred_on: ~D[2026-10-28]}}

    states =
      engine
      |> AbsenceBoard.classify(%{}, contacted, %{})
      |> Map.fetch!(:rows)
      |> Map.new(&{&1.profile.id, &1.state})

    assert states == %{"a" => :contacted, "b" => :needs_contact}
  end

  test "from_engine marks people with an open absence case as :in_case" do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    %{track: track} = track!(admin, group.organization_id)
    SgAdmin.FollowUp.set_absence_followup!(track, actor: admin)
    ana = Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Ana"})
    beto = Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Beto"})
    open_case!(admin, track, ana, %{})

    engine = %{
      alerts: [%{profile: ana}, %{profile: beto}],
      followups: [],
      no_data: [],
      settings: %{window_weeks: 4}
    }

    assert %{rows: rows} = AbsenceBoard.from_engine(engine, admin)

    assert Map.new(rows, &{&1.profile.name, &1.state}) ==
             %{"Ana" => :in_case, "Beto" => :needs_contact}
  end
end
