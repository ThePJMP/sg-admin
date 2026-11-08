defmodule SgAdmin.DemoSeedsTest do
  @moduledoc """
  The demo data (`seeds.exs` + `seeds_usabilidad.exs` + `seeds_taller.exs`, what
  `reset_demo` loads) must keep carrying the scenarios the usability guide
  relies on. If a seed or a rule drifts, this fails before a session does.
  """
  use SgAdmin.DataCase, async: true
  import ExUnit.CaptureIO
  require Ash.Query

  alias SgAdmin.Accounts.User
  alias SgAdmin.FollowUp.{AbsenceBoard, LeaderHealth}
  alias SgAdmin.Groups
  alias SgAdmin.Groups.PendingApprovals

  setup do
    capture_io(fn ->
      for file <- ~w(seeds.exs seeds_usabilidad.exs seeds_taller.exs),
          do: Code.eval_file(Path.join("priv/repo", file))
    end)

    :ok
  end

  defp user!(email) do
    User
    |> Ash.Query.filter(email == ^email)
    |> Ash.Query.load(:profile)
    |> Ash.read_one!(authorize?: false)
  end

  defp scope(user) do
    Groups.list_groups_led_by!(actor: user, query: [filter: [leaders: [id: user.profile.id]]])
  end

  defp team(email) do
    user = user!(email)
    LeaderHealth.for_scope(scope(user), user, SgAdmin.LocalDate.today())
  end

  test "Laura Mendoza sees Rosa and Diego «Sin movimiento» in Tu equipo" do
    stalled = for %{state: :stalled} = h <- team("laura.mendoza@example.com"), do: h.profile.name

    assert "Rosa Medina" in stalled
    assert "Diego Castro" in stalled
  end

  test "Valentina's alert says she missed again after the contact" do
    rosa = user!("rosa.medina@example.com")
    group_ids = rosa |> scope() |> Enum.map(& &1.id)

    board = AbsenceBoard.build(group_ids, rosa)
    row = Enum.find(board.rows, &(&1.profile.name == "Valentina Rojas"))

    assert row.state == :needs_contact
    assert row.last_contact
    assert Date.compare(row.last_contact.occurred_on, row.last_absence_on) == :lt
  end

  test "Laura has two suggestions to answer, oldest first; the group's own leader has none" do
    laura = user!("laura.mendoza@example.com")
    today = SgAdmin.LocalDate.today()

    assert [%{days: 6}, %{days: 1}] = approvals = PendingApprovals.for_actor(laura, today)

    assert Enum.map(approvals, & &1.membership.profile.name) ==
             ["Beatriz Montalvo", "Óscar Peralta"]

    assert PendingApprovals.for_actor(user!("juan.perez@example.com"), today) == []
  end

  test "the workshop supervisor sees the ten leaders stalled and two suggestions" do
    supervisor = user!("supervisor.taller@example.com")

    assert [_ | _] = health = team("supervisor.taller@example.com")
    assert length(health) == 10
    assert Enum.all?(health, &(&1.state == :stalled))

    assert length(PendingApprovals.for_actor(supervisor, SgAdmin.LocalDate.today())) == 2
  end

  test "a freshly seeded demo has the silence notice on, and Sofía's groups with no history are silent" do
    sofia = user!("sofia.guzman@example.com")
    ids = sofia |> scope() |> SgAdmin.Groups.Queries.GroupSubtree.ids()

    assert [_ | _] = SgAdmin.Groups.AttendanceAlerts.for_groups(ids).silent_groups
  end
end
