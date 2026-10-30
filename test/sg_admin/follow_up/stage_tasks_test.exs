defmodule SgAdmin.FollowUp.StageTasksTest do
  @moduledoc """
  Tasks a case receives from its stage's templates (ETAPA_10.md §8, 10d): on
  opening and on entering a stage, without duplicates; rebuilt for the new
  owner on reassignment; cancelled on close or when the capture is undone;
  coordinators as the fallback when there is no owner.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.Activity

  defp today, do: SgAdmin.LocalDate.today()

  defp setup! do
    admin = admin_actor()
    group = create_group!(admin, "Los Olivos")

    %{track: track, stages: [first, second], reasons: [reason | _]} =
      track!(admin, group.organization_id)

    {_leader_user, leader} = leader_of!(admin, group, "Lider Uno")
    {_other_user, other_leader} = leader_of!(admin, group, "Lider Dos")
    {_coordinator_user, coordinator} = team_user!(admin, track, :coordinator, "Coordi")
    person = Ash.Seed.seed!(Profile, %{name: "Ana Visita"})
    add_member!(admin, group, person)

    %{
      admin: admin,
      group: group,
      track: track,
      first: first,
      second: second,
      reason: reason,
      leader: leader,
      other_leader: other_leader,
      coordinator: coordinator,
      person: person
    }
  end

  defp template!(ctx, stage, body, days, assignee) do
    FollowUp.create_stage_task_template!(
      %{stage_id: stage.id, body: body, days: days, assignee: assignee},
      actor: ctx.admin
    )
  end

  defp open!(ctx, attrs \\ %{}), do: open_case!(ctx.admin, ctx.track, ctx.person, attrs)

  defp tasks(follow_up, status \\ nil) do
    Activity
    |> Ash.Query.filter(follow_up_case_id == ^follow_up.id and kind == :task)
    |> then(&if(status, do: Ash.Query.filter(&1, status == ^status), else: &1))
    |> Ash.Query.sort(:inserted_at)
    |> Ash.read!(authorize?: false)
  end

  defp by_body(tasks), do: Map.new(tasks, &{&1.body, &1})

  describe "on opening the case (first stage)" do
    test "creates each template's task, assigned and due as configured" do
      ctx = setup!()
      owner_template = template!(ctx, ctx.first, "Primera visita", 3, :owner)
      template!(ctx, ctx.first, "Revisar el caso", 7, :coordinator)
      template!(ctx, ctx.second, "Invitar a clases", 1, :owner)

      follow_up = open!(ctx, %{owner_id: ctx.leader.id})

      assert %{"Primera visita" => visit, "Revisar el caso" => review} =
               by_body(tasks(follow_up, :pending))

      assert map_size(by_body(tasks(follow_up))) == 2
      assert visit.assigned_to_id == ctx.leader.id
      assert visit.due_on == Date.add(today(), 3)
      assert visit.profile_id == ctx.person.id
      assert visit.stage_task_template_id == owner_template.id
      assert review.assigned_to_id == ctx.coordinator.id
      assert review.due_on == Date.add(today(), 7)
    end

    test "a template with 0 days is due the same day" do
      ctx = setup!()
      template!(ctx, ctx.first, "Saludar", 0, :owner)

      assert [%{due_on: due}] = tasks(open!(ctx, %{owner_id: ctx.leader.id}))
      assert due == today()
    end

    test "without an owner an :owner template goes to the coordinators" do
      ctx = setup!()
      template!(ctx, ctx.first, "Primera visita", 3, :owner)

      assert [%{assigned_to_id: assigned}] = tasks(open!(ctx))
      assert assigned == ctx.coordinator.id
    end

    test "with no owner and no coordinators nothing is created" do
      ctx = setup!()
      template!(ctx, ctx.first, "Primera visita", 3, :owner)

      [team_member] = FollowUp.list_track_team_members!(authorize?: false)
      FollowUp.destroy_track_team_member!(team_member, actor: ctx.admin)

      assert [] == tasks(open!(ctx))
    end

    test "a track with several coordinators creates one task for each" do
      ctx = setup!()
      template!(ctx, ctx.first, "Revisar el caso", 7, :coordinator)
      {_, second_coordinator} = team_user!(ctx.admin, ctx.track, :coordinator, "Coordi Dos")

      assigned = ctx |> open!() |> tasks() |> Enum.map(& &1.assigned_to_id) |> Enum.sort()
      assert assigned == Enum.sort([ctx.coordinator.id, second_coordinator.id])
    end

    test "an archived template is ignored" do
      ctx = setup!()
      template = template!(ctx, ctx.first, "Vieja", 1, :owner)
      FollowUp.destroy_stage_task_template!(template, actor: ctx.admin)

      assert [] == tasks(open!(ctx, %{owner_id: ctx.leader.id}))
    end
  end

  describe "on entering a stage" do
    test "moving to a stage creates that stage's tasks" do
      ctx = setup!()
      template!(ctx, ctx.second, "Invitar a clases", 1, :owner)
      follow_up = open!(ctx, %{owner_id: ctx.leader.id})
      assert [] == tasks(follow_up)

      FollowUp.set_case_stage!(follow_up, %{stage_id: ctx.second.id}, actor: ctx.admin)

      assert [%{body: "Invitar a clases", assigned_to_id: assigned}] = tasks(follow_up)
      assert assigned == ctx.leader.id
    end

    test "going back and forth does not duplicate a pending task" do
      ctx = setup!()
      template!(ctx, ctx.first, "Primera visita", 3, :owner)
      follow_up = open!(ctx, %{owner_id: ctx.leader.id})

      follow_up =
        FollowUp.set_case_stage!(follow_up, %{stage_id: ctx.second.id}, actor: ctx.admin)

      FollowUp.set_case_stage!(follow_up, %{stage_id: ctx.first.id}, actor: ctx.admin)

      assert [_one] = tasks(follow_up)
    end

    test "re-entering after the task was done creates a new one" do
      ctx = setup!()
      template!(ctx, ctx.first, "Primera visita", 3, :owner)
      follow_up = open!(ctx, %{owner_id: ctx.leader.id})
      [task] = tasks(follow_up)
      FollowUp.complete_activity!(task, authorize?: false)

      follow_up =
        FollowUp.set_case_stage!(follow_up, %{stage_id: ctx.second.id}, actor: ctx.admin)

      FollowUp.set_case_stage!(follow_up, %{stage_id: ctx.first.id}, actor: ctx.admin)

      assert [:done, :pending] == follow_up |> tasks() |> Enum.map(& &1.status) |> Enum.sort()
    end

    test "the previous stage's pending tasks are left alone" do
      ctx = setup!()
      template!(ctx, ctx.first, "Primera visita", 3, :owner)
      follow_up = open!(ctx, %{owner_id: ctx.leader.id})

      FollowUp.set_case_stage!(follow_up, %{stage_id: ctx.second.id}, actor: ctx.admin)

      assert [%{status: :pending}] = tasks(follow_up)
    end
  end

  describe "on changing the owner" do
    test "owner tasks move to the new owner keeping their due date; coordinator tasks stay" do
      ctx = setup!()
      template!(ctx, ctx.first, "Primera visita", 3, :owner)
      template!(ctx, ctx.first, "Revisar el caso", 7, :coordinator)
      follow_up = open!(ctx, %{owner_id: ctx.leader.id})
      [original] = Enum.filter(tasks(follow_up), &(&1.body == "Primera visita"))

      FollowUp.assign_case_owner!(follow_up, %{owner_id: ctx.other_leader.id}, actor: ctx.admin)

      pending = by_body(tasks(follow_up, :pending))
      assert pending["Primera visita"].assigned_to_id == ctx.other_leader.id
      assert pending["Primera visita"].due_on == original.due_on
      assert pending["Revisar el caso"].assigned_to_id == ctx.coordinator.id

      assert [%{id: old_id}] = tasks(follow_up, :cancelled)
      assert old_id == original.id
    end

    test "removing the owner sends the owner tasks to the coordinators" do
      ctx = setup!()
      template!(ctx, ctx.first, "Primera visita", 3, :owner)
      follow_up = open!(ctx, %{owner_id: ctx.leader.id})

      FollowUp.assign_case_owner!(follow_up, %{owner_id: nil}, actor: ctx.admin)

      assert [%{assigned_to_id: assigned}] = tasks(follow_up, :pending)
      assert assigned == ctx.coordinator.id
    end

    test "a reassignment to the same owner changes nothing" do
      ctx = setup!()
      template!(ctx, ctx.first, "Primera visita", 3, :owner)
      follow_up = open!(ctx, %{owner_id: ctx.leader.id})

      FollowUp.assign_case_owner!(follow_up, %{owner_id: ctx.leader.id}, actor: ctx.admin)

      assert [%{status: :pending}] = tasks(follow_up)
    end
  end

  describe "on closing" do
    test "pending template tasks are cancelled; done ones and manual tasks are not" do
      ctx = setup!()
      template!(ctx, ctx.first, "Primera visita", 3, :owner)
      template!(ctx, ctx.first, "Revisar el caso", 7, :coordinator)
      follow_up = open!(ctx, %{owner_id: ctx.leader.id})

      done = follow_up |> tasks() |> Enum.find(&(&1.body == "Primera visita"))
      FollowUp.complete_activity!(done, authorize?: false)

      manual =
        Ash.Seed.seed!(Activity, %{
          kind: :task,
          status: :pending,
          body: "Mía",
          profile_id: ctx.person.id,
          follow_up_case_id: follow_up.id,
          assigned_to_id: ctx.leader.id
        })

      FollowUp.close_case_by_exception!(
        follow_up,
        %{closure_reason_id: ctx.reason.id, closure_note: "Prueba"},
        actor: ctx.admin
      )

      statuses = follow_up |> tasks() |> Map.new(&{&1.body, &1.status})
      assert statuses["Primera visita"] == :done
      assert statuses["Revisar el caso"] == :cancelled
      assert Ash.reload!(manual, authorize?: false).status == :pending
    end
  end

  test "undoing a capture cancels the tasks the case had generated" do
    ctx = setup!()
    template = template!(ctx, ctx.first, "Revisar el caso", 7, :coordinator)
    follow_up = open!(ctx)

    FollowUp.undo_case_capture!(follow_up, actor: ctx.admin)

    assert [%{status: :cancelled}] =
             Activity
             |> Ash.Query.filter(stage_task_template_id == ^template.id)
             |> Ash.read!(authorize?: false)
  end
end
