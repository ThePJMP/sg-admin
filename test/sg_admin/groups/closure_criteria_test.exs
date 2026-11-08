defmodule SgAdmin.Groups.ClosureCriteriaTest do
  @moduledoc """
  Criterios de cierre (`design_handoff_asistencia/ETAPA_10.md` §3.3, §12):
  parámetros validados por tipo, evaluación derivada (asistencia, membresía,
  contactos, tiempo), marcas manuales, el bloqueo de "proponer cierre" y la
  copia de lo exigido al cerrar. Incluye el caso de referencia del reporte
  semanal de nuevos creyentes, armado solo con configuración.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.FollowUp
  alias SgAdmin.Groups.{Event, GroupType, Meeting}
  alias SgAdmin.FollowUp.CaseCriteria

  setup do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")
    %{track: track, reasons: [integrated | _]} = track!(admin, group.organization_id)
    {leader, leader_profile} = leader_of!(admin, group)
    person = Ash.Seed.seed!(Profile, %{name: "Ana Nueva"})
    add_member!(admin, group, person)
    follow_up = open_case!(admin, track, person, %{owner_id: leader_profile.id})

    %{
      admin: admin,
      group: group,
      track: track,
      integrated: integrated,
      leader: leader,
      leader_profile: leader_profile,
      person: person,
      follow_up: follow_up
    }
  end

  defp criterion!(ctx, kind, label, params \\ %{}, opts \\ []) do
    FollowUp.create_closure_criterion!(
      %{
        track_id: ctx.track.id,
        kind: kind,
        label: label,
        params: params,
        required?: Keyword.get(opts, :required?, true)
      },
      actor: ctx.admin
    )
  end

  defp event!(ctx, title, defines_presence? \\ false) do
    Ash.Seed.seed!(Event, %{
      organization_id: ctx.group.organization_id,
      title: title,
      is_recurring?: false,
      defines_presence?: defines_presence?
    })
  end

  defp attend!(ctx, event, week_date) do
    meeting =
      Ash.Seed.seed!(Meeting, %{
        group_id: ctx.group.id,
        event_id: event.id,
        week_date: week_date
      })

    Ash.Seed.seed!(SgAdmin.Groups.Attendance, %{
      profile_id: ctx.person.id,
      meeting_id: meeting.id,
      status: :present
    })
  end

  defp result_for(ctx, criterion) do
    ctx.follow_up
    |> CaseCriteria.evaluate()
    |> Enum.find(&(&1.criterion.id == criterion.id))
  end

  describe "params" do
    test "are cast from form strings and unknown keys are dropped", ctx do
      c =
        criterion!(ctx, :attendance, "Asistencia", %{
          "count" => "3",
          "weeks" => "6",
          "event_ids" => [""],
          "bogus" => "x"
        })

      assert c.params == %{"count" => 3, "weeks" => 6}
    end

    test "each kind rejects what it cannot work with", ctx do
      for {kind, params} <- [
            {:attendance, %{}},
            {:attendance, %{"count" => "0"}},
            {:membership, %{}},
            {:activity_count, %{"count" => "1", "kinds" => []}},
            {:time_elapsed, %{"days" => "abc"}},
            {:manual_count, %{}}
          ] do
        assert {:error, %Ash.Error.Invalid{}} =
                 FollowUp.create_closure_criterion(
                   %{track_id: ctx.track.id, kind: kind, label: "x", params: params},
                   actor: ctx.admin
                 ),
               "#{kind} #{inspect(params)} should be rejected"
      end
    end

    test "only admins configure criteria", ctx do
      assert {:error, %Ash.Error.Forbidden{}} =
               FollowUp.create_closure_criterion(
                 %{track_id: ctx.track.id, kind: :manual_check, label: "x"},
                 actor: ctx.leader
               )
    end
  end

  describe "evaluation" do
    test "attendance counts present marks at the chosen events since the case opened", ctx do
      celebration = event!(ctx, "Celebración")
      other = event!(ctx, "Otro")

      c =
        criterion!(ctx, :attendance, "Celebración x2", %{
          "count" => 2,
          "event_ids" => [celebration.id]
        })

      week = Date.beginning_of_week(SgAdmin.LocalDate.today())
      attend!(ctx, celebration, week)
      attend!(ctx, other, week)
      assert %{met?: false, current: 1, target: 2} = result_for(ctx, c)

      attend!(ctx, celebration, Date.add(week, 7))
      assert %{met?: true, current: 2, target: 2} = result_for(ctx, c)
    end

    test "attendance before the case opened does not count", ctx do
      celebration = event!(ctx, "Celebración")

      c =
        criterion!(ctx, :attendance, "Celebración", %{
          "count" => 1,
          "event_ids" => [celebration.id]
        })

      attend!(ctx, celebration, Date.add(SgAdmin.LocalDate.today(), -60))

      assert %{met?: false, current: 0} = result_for(ctx, c)
    end

    test "attendance defaults to the events that define presence", ctx do
      presence = event!(ctx, "Grupo", true)
      plain = event!(ctx, "Otro", false)
      c = criterion!(ctx, :attendance, "Presencia", %{"count" => 1})
      week = Date.beginning_of_week(SgAdmin.LocalDate.today())

      attend!(ctx, plain, week)
      assert %{met?: false} = result_for(ctx, c)

      attend!(ctx, presence, week)
      assert %{met?: true} = result_for(ctx, c)
    end

    test "membership looks at the group type, guests only when asked", ctx do
      type =
        GroupType
        |> Ash.Changeset.for_create(
          :create,
          %{name: "Hogar", organization_id: ctx.group.organization_id, allow_root?: true},
          actor: ctx.admin
        )
        |> Ash.create!()

      household =
        SgAdmin.Groups.Group
        |> Ash.Changeset.for_create(
          :create,
          %{name: "HdC 1", organization_id: ctx.group.organization_id, group_type_id: type.id},
          actor: ctx.admin
        )
        |> Ash.create!()

      strict = criterion!(ctx, :membership, "En un hogar", %{"group_type_id" => type.id})

      lenient =
        criterion!(ctx, :membership, "Invitado en un hogar", %{
          "group_type_id" => type.id,
          "include_guests?" => true
        })

      SgAdmin.Groups.Membership
      |> Ash.Changeset.for_create(
        :create,
        %{profile_id: ctx.person.id, group_id: household.id, kind: :guest},
        actor: ctx.admin
      )
      |> Ash.create!()

      assert %{met?: false} = result_for(ctx, strict)
      assert %{met?: true} = result_for(ctx, lenient)
    end

    test "activity_count counts done contacts of the chosen kinds", ctx do
      c = criterion!(ctx, :activity_count, "Visitado", %{"count" => 1, "kinds" => ["visit"]})

      FollowUp.log_activity!(%{kind: :call, profile_id: ctx.person.id, body: "llamada"},
        actor: ctx.leader
      )

      assert %{met?: false, current: 0} = result_for(ctx, c)

      FollowUp.log_activity!(%{kind: :visit, profile_id: ctx.person.id, body: "visita"},
        actor: ctx.leader
      )

      assert %{met?: true, current: 1} = result_for(ctx, c)
    end

    test "an attempt that did not reach the person is recorded but does not count", ctx do
      c = criterion!(ctx, :activity_count, "Visitado", %{"count" => 1, "kinds" => ["visit"]})

      attempt =
        FollowUp.log_activity!(
          %{kind: :visit, profile_id: ctx.person.id, outcome: :not_reached, body: "no estaba"},
          actor: ctx.leader
        )

      assert attempt.outcome == :not_reached
      assert %{met?: false, current: 0} = result_for(ctx, c)

      FollowUp.log_activity!(%{kind: :visit, profile_id: ctx.person.id}, actor: ctx.leader)

      assert %{met?: true, current: 1} = result_for(ctx, c)
    end

    test "a contact that happened before the case opened does not count", ctx do
      c = criterion!(ctx, :activity_count, "Llamada", %{"count" => 1, "kinds" => ["call"]})
      before_opening = Date.add(SgAdmin.LocalDate.today(), -3)

      FollowUp.log_activity!(
        %{kind: :call, profile_id: ctx.person.id, occurred_on: before_opening},
        actor: ctx.leader
      )

      assert %{met?: false, current: 0} = result_for(ctx, c)
    end

    test "a contact can be linked to the person's open case, and only to theirs", ctx do
      activity =
        FollowUp.log_activity!(
          %{kind: :call, profile_id: ctx.person.id, follow_up_case_id: ctx.follow_up.id},
          actor: ctx.leader
        )

      assert activity.follow_up_case_id == ctx.follow_up.id

      other = open_case!(ctx.admin, ctx.track, Ash.Seed.seed!(Profile, %{name: "Beto"}))

      assert {:error, error} =
               FollowUp.log_activity(
                 %{kind: :call, profile_id: ctx.person.id, follow_up_case_id: other.id},
                 actor: ctx.leader
               )

      assert Exception.message(error) =~ "caso abierto de esa persona"
    end

    test "time_elapsed counts days since the case opened", ctx do
      c = criterion!(ctx, :time_elapsed, "Un mes", %{"days" => 30})
      assert %{met?: false} = result_for(ctx, c)

      old =
        open_case!(ctx.admin, ctx.track, Ash.Seed.seed!(Profile, %{name: "Antigua"}), %{
          opened_at: DateTime.add(DateTime.utc_now(), -40 * 86_400, :second)
        })

      assert %{met?: true} = old |> CaseCriteria.evaluate() |> hd()
    end

    test "evaluate_many gives each case its own results", ctx do
      c = criterion!(ctx, :manual_check, "Fiesta")
      other = open_case!(ctx.admin, ctx.track, Ash.Seed.seed!(Profile, %{name: "Beto"}))

      FollowUp.mark_case_check!(%{follow_up_case_id: ctx.follow_up.id, criterion_id: c.id},
        actor: ctx.leader
      )

      results = CaseCriteria.evaluate_many([ctx.follow_up, other])
      assert [%{met?: true}] = results[ctx.follow_up.id]
      assert [%{met?: false}] = results[other.id]
      assert {1, 1} = CaseCriteria.required_progress(results[ctx.follow_up.id])
    end
  end

  describe "manual marks" do
    test "check/uncheck by the owner; a count tracks progress and can be updated", ctx do
      check = criterion!(ctx, :manual_check, "Fiesta de bienvenida")
      lessons = criterion!(ctx, :manual_count, "Lecciones", %{"target" => 3})
      case_id = ctx.follow_up.id

      mark =
        FollowUp.mark_case_check!(%{follow_up_case_id: case_id, criterion_id: check.id},
          actor: ctx.leader
        )

      assert mark.checked_by_id == ctx.leader_profile.id
      assert %{met?: true} = result_for(ctx, check)

      FollowUp.mark_case_check!(%{follow_up_case_id: case_id, criterion_id: lessons.id, value: 2},
        actor: ctx.leader
      )

      assert %{met?: false, current: 2, target: 3} = result_for(ctx, lessons)

      FollowUp.mark_case_check!(%{follow_up_case_id: case_id, criterion_id: lessons.id, value: 3},
        actor: ctx.leader
      )

      assert %{met?: true} = result_for(ctx, lessons)

      assert 1 ==
               FollowUp.CaseCheck
               |> Ash.Query.filter(criterion_id == ^lessons.id)
               |> Ash.count!(authorize?: false)

      FollowUp.clear_case_check!(mark, actor: ctx.leader)
      assert %{met?: false} = result_for(ctx, check)
    end

    test "only people who work the case may mark it", ctx do
      check = criterion!(ctx, :manual_check, "Fiesta")
      other_group = create_group!(ctx.admin, "Otra red", ctx.group.organization_id)
      {outsider, _} = leader_of!(ctx.admin, other_group, "Lider Ajeno")
      {coordinator, _} = team_user!(ctx.admin, ctx.track, :coordinator)
      attrs = %{follow_up_case_id: ctx.follow_up.id, criterion_id: check.id}

      assert {:error, %Ash.Error.Forbidden{}} = FollowUp.mark_case_check(attrs, actor: outsider)
      assert {:ok, _} = FollowUp.mark_case_check(attrs, actor: coordinator)
    end

    test "automatic criteria, other tracks' criteria and closed cases are refused", ctx do
      auto = criterion!(ctx, :time_elapsed, "Tiempo", %{"days" => 1})
      %{track: other_track} = track!(ctx.admin, ctx.group.organization_id)

      foreign =
        FollowUp.create_closure_criterion!(
          %{track_id: other_track.id, kind: :manual_check, label: "Ajeno"},
          actor: ctx.admin
        )

      count = criterion!(ctx, :manual_count, "Lecciones", %{"target" => 2})
      case_id = ctx.follow_up.id

      for attrs <- [
            %{follow_up_case_id: case_id, criterion_id: auto.id},
            %{follow_up_case_id: case_id, criterion_id: foreign.id},
            %{follow_up_case_id: case_id, criterion_id: count.id}
          ] do
        assert {:error, %Ash.Error.Invalid{}} = FollowUp.mark_case_check(attrs, actor: ctx.leader)
      end

      FollowUp.close_case_by_exception!(
        ctx.follow_up,
        %{closure_reason_id: ctx.integrated.id, closure_note: "x"},
        actor: ctx.admin
      )

      manual = criterion!(ctx, :manual_check, "Tarde")

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.mark_case_check(%{follow_up_case_id: case_id, criterion_id: manual.id},
                 actor: ctx.admin
               )
    end
  end

  describe "closing" do
    test "proposing waits for the required criteria; optional ones don't block", ctx do
      required = criterion!(ctx, :manual_check, "Fiesta de bienvenida")
      criterion!(ctx, :manual_check, "Extra", %{}, required?: false)

      assert {:error, %Ash.Error.Invalid{} = error} =
               FollowUp.propose_case_closure(ctx.follow_up, actor: ctx.leader)

      assert Exception.message(error) =~ "Fiesta de bienvenida"
      refute Exception.message(error) =~ "Extra"

      FollowUp.mark_case_check!(%{follow_up_case_id: ctx.follow_up.id, criterion_id: required.id},
        actor: ctx.leader
      )

      assert {:ok, %{status: :closure_requested}} =
               FollowUp.propose_case_closure(ctx.follow_up, actor: ctx.leader)
    end

    test "the exception path skips the criteria and the snapshot records what was demanded",
         ctx do
      criterion!(ctx, :manual_check, "Fiesta de bienvenida")

      closed =
        FollowUp.close_case_by_exception!(
          ctx.follow_up,
          %{closure_reason_id: ctx.integrated.id, closure_note: "Pidió cerrar"},
          actor: ctx.admin
        )

      assert %{"exception" => true, "criteria" => [item]} = closed.closure_snapshot

      assert %{
               "label" => "Fiesta de bienvenida",
               "kind" => "manual_check",
               "met" => false,
               "required" => true
             } = item
    end

    test "a normal closure freezes the met state; later config changes don't rewrite it", ctx do
      check = criterion!(ctx, :manual_check, "Fiesta")

      FollowUp.mark_case_check!(%{follow_up_case_id: ctx.follow_up.id, criterion_id: check.id},
        actor: ctx.leader
      )

      {coordinator, _} = team_user!(ctx.admin, ctx.track, :coordinator)

      proposed = FollowUp.propose_case_closure!(ctx.follow_up, actor: ctx.leader)

      closed =
        FollowUp.approve_case_closure!(
          proposed,
          %{closure_reason_id: ctx.integrated.id, closure_note: "Ya asiste"},
          actor: coordinator
        )

      FollowUp.update_closure_criterion!(check, %{label: "Renombrado"}, actor: ctx.admin)

      reloaded = Ash.get!(FollowUp.FollowUpCase, closed.id, authorize?: false)

      assert %{"exception" => false, "criteria" => [%{"label" => "Fiesta", "met" => true}]} =
               reloaded.closure_snapshot
    end
  end

  describe "sources" do
    test "a case keeps its source; one from another track is refused", ctx do
      source =
        FollowUp.create_case_source!(%{track_id: ctx.track.id, name: "Tarjeta de visita"},
          actor: ctx.admin
        )

      %{track: other} = track!(ctx.admin, ctx.group.organization_id)

      foreign =
        FollowUp.create_case_source!(%{track_id: other.id, name: "Ajena"}, actor: ctx.admin)

      case =
        open_case!(ctx.admin, ctx.track, Ash.Seed.seed!(Profile, %{name: "Eva"}), %{
          source_id: source.id
        })

      assert case.source_id == source.id

      assert {:error, %Ash.Error.Invalid{}} =
               FollowUp.open_follow_up_case(
                 %{
                   profile_id: Ash.Seed.seed!(Profile, %{name: "Fer"}).id,
                   track_id: ctx.track.id,
                   source_id: foreign.id
                 },
                 actor: ctx.admin
               )
    end
  end
end
