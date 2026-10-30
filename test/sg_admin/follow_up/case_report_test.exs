defmodule SgAdmin.FollowUp.CaseReportTest do
  @moduledoc """
  The weekly report (ETAPA_10.md §12, 10d): who owes one (`CaseReports`),
  submitting/correcting it, and who may.
  """
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.CaseReports

  # A Wednesday, so "Thursday" (4) is still ahead and "Tuesday" (2) has passed.
  @wednesday ~D[2026-10-28]

  defp setup! do
    admin = admin_actor()
    org = create_organization!(admin)
    group = create_group!(admin, "Grupo", org.id)
    %{track: track, stages: [first, second]} = track!(admin, org.id)
    {leader, leader_profile} = leader_of!(admin, group)
    {_, person} = {nil, Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Ana"})}
    add_member!(admin, group, person)

    %{
      admin: admin,
      track: track,
      first: first,
      second: second,
      leader: leader,
      leader_profile: leader_profile,
      person: person
    }
  end

  defp open_owned!(ctx, attrs \\ %{}) do
    open_case!(
      ctx.admin,
      ctx.track,
      ctx.person,
      Map.merge(%{owner_id: ctx.leader_profile.id}, attrs)
    )
  end

  defp ask_reports!(ctx, weekday) do
    FollowUp.update_follow_up_track!(ctx.track, %{report_weekday: weekday}, actor: ctx.admin)
  end

  describe "period_start/1 and due_on/2" do
    test "weeks are Monday to Sunday" do
      assert CaseReports.period_start(~D[2026-10-28]) == ~D[2026-10-26]
      assert CaseReports.period_start(~D[2026-11-01]) == ~D[2026-10-26]
      assert CaseReports.due_on(~D[2026-10-28], 4) == ~D[2026-10-29]
    end
  end

  describe "pending/1" do
    test "nothing is pending while the track asks for no reports" do
      ctx = setup!()
      open_owned!(ctx)

      assert [] == CaseReports.pending(today: @wednesday)
    end

    test "a case falls due on the track's weekday, not before" do
      ctx = setup!()
      follow_up = open_owned!(ctx)
      ask_reports!(ctx, 4)

      assert [] == CaseReports.pending(today: @wednesday)
      assert [%{id: id}] = CaseReports.pending(today: Date.add(@wednesday, 1))
      assert id == follow_up.id
      assert [%{id: ^id}] = CaseReports.pending(today: Date.add(@wednesday, 4))
    end

    test "a delivered report clears it for that week only" do
      ctx = setup!()
      follow_up = open_owned!(ctx)
      ask_reports!(ctx, 2)

      FollowUp.submit_case_report!(%{follow_up_case_id: follow_up.id}, actor: ctx.leader)

      today = SgAdmin.LocalDate.today()
      assert [] == CaseReports.pending(today: today)
      assert [_] = CaseReports.pending(today: Date.add(today, 7))
    end

    test "a stage that doesn't require a report exempts its cases" do
      ctx = setup!()
      follow_up = open_owned!(ctx)
      FollowUp.set_case_stage!(follow_up, %{stage_id: ctx.second.id}, actor: ctx.admin)
      ask_reports!(ctx, 1)

      FollowUp.update_consolidation_stage!(ctx.second, %{requires_report?: false},
        actor: ctx.admin
      )

      assert [] == CaseReports.pending(today: @wednesday)
    end

    test "closed cases and other owners are filtered out" do
      ctx = setup!()
      open_owned!(ctx)
      ask_reports!(ctx, 1)

      assert [_] = CaseReports.pending(owner_id: ctx.leader_profile.id, today: @wednesday)
      assert [] == CaseReports.pending(owner_id: ctx.person.id, today: @wednesday)
      assert [_] = CaseReports.pending(track_id: ctx.track.id, today: @wednesday)
    end
  end

  describe "submit_case_report" do
    test "stamps the period, author and a snapshot, and a second submit corrects it" do
      ctx = setup!()
      follow_up = open_owned!(ctx)
      ask_reports!(ctx, 4)

      report =
        FollowUp.submit_case_report!(%{follow_up_case_id: follow_up.id, comment: "Bien"},
          actor: ctx.leader
        )

      assert report.period_start == CaseReports.period_start(SgAdmin.LocalDate.today())
      assert report.submitted_by_id == ctx.leader_profile.id
      assert %{"criteria" => _} = report.snapshot

      corrected =
        FollowUp.submit_case_report!(%{follow_up_case_id: follow_up.id, comment: "Mejor"},
          actor: ctx.leader
        )

      assert corrected.id == report.id
      assert corrected.comment == "Mejor"
      assert [_] = FollowUp.list_case_reports!(authorize?: false)
    end

    test "is refused when the track asks for no reports" do
      ctx = setup!()
      follow_up = open_owned!(ctx)

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.submit_case_report(%{follow_up_case_id: follow_up.id}, actor: ctx.admin)
    end

    test "is refused on a closed case" do
      ctx = setup!()
      follow_up = open_owned!(ctx)
      ask_reports!(ctx, 4)
      [reason | _] = FollowUp.list_closure_reasons!(ctx.track.id, authorize?: false)

      FollowUp.close_case_by_exception!(
        follow_up,
        %{closure_reason_id: reason.id, closure_note: "Prueba"},
        actor: ctx.admin
      )

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.submit_case_report(%{follow_up_case_id: follow_up.id}, actor: ctx.admin)
    end

    test "a leader outside the person's branch cannot report" do
      ctx = setup!()
      follow_up = open_owned!(ctx)
      ask_reports!(ctx, 4)

      org_id = ctx.track.organization_id
      other = create_group!(ctx.admin, "Otro", org_id)
      {stranger, _} = leader_of!(ctx.admin, other, "Ajeno")

      assert {:error, %Ash.Error.Forbidden{}} =
               FollowUp.submit_case_report(%{follow_up_case_id: follow_up.id}, actor: stranger)
    end
  end
end
