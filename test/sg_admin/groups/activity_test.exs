defmodule SgAdmin.Groups.ActivityTest do
  @moduledoc """
  Covers the Etapa 8b surface on top of the Etapa 8a `Activity` core
  (`design_handoff_asistencia/ETAPA_8.md`): `assigned_to_id` must be the
  actor's own profile or someone they manage (`Validations.AssignedToInScope`),
  completing a recurring task regenerates the next occurrence with `due_on`
  shifted by the interval (`Changes.GenerateNextRecurrence`), `postpone`
  bumps `due_on` a week, and `destroy` is author-or-admin only.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, GroupType, Membership, Organization}
  alias SgAdmin.FollowUp.Activity

  defp admin_actor do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp actor_with_profile!(name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})
    {user, profile}
  end

  # leader (group's leader) manages sub_leader (a member of the same group)
  # and target (also a member); outsider belongs to nothing here.
  defp setup! do
    admin = admin_actor()

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Test Org"}, actor: admin)
      |> Ash.create!()

    type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Grupo", organization_id: org.id, allow_root?: true},
        actor: admin
      )
      |> Ash.create!()

    group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Los Olivos", organization_id: org.id, group_type_id: type.id},
        actor: admin
      )
      |> Ash.create!()

    {leader_user, leader_profile} = actor_with_profile!("Leader")
    {sub_leader_user, sub_leader_profile} = actor_with_profile!("SubLeader")
    {_target_user, target_profile} = actor_with_profile!("Target")
    {outsider_user, outsider_profile} = actor_with_profile!("Outsider")

    for {profile, role} <- [
          {leader_profile, :leader},
          {sub_leader_profile, :leader},
          {target_profile, :member}
        ] do
      Membership
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, profile_id: profile.id, role: role},
        actor: admin
      )
      |> Ash.create!()
    end

    %{
      admin: admin,
      leader_user: leader_user,
      leader_profile: leader_profile,
      sub_leader_user: sub_leader_user,
      sub_leader_profile: sub_leader_profile,
      target_profile: target_profile,
      outsider_user: outsider_user,
      outsider_profile: outsider_profile
    }
  end

  describe "add_task assigned_to scope" do
    test "a leader can assign a task to a sub-leader they manage" do
      %{leader_user: leader_user, sub_leader_profile: sub_leader, target_profile: target} =
        setup!()

      assert {:ok, task} =
               Activity
               |> Ash.Changeset.for_create(
                 :add_task,
                 %{
                   body: "Visitar",
                   due_on: ~D[2026-09-20],
                   profile_id: target.id,
                   assigned_to_id: sub_leader.id
                 },
                 actor: leader_user
               )
               |> Ash.create()

      assert task.assigned_to_id == sub_leader.id
      assert task.status == :pending
      assert task.kind == :task
    end

    test "a leader can assign a task to themselves" do
      %{leader_user: leader_user, leader_profile: leader_profile, target_profile: target} =
        setup!()

      assert {:ok, task} =
               Activity
               |> Ash.Changeset.for_create(
                 :add_task,
                 %{body: "Visitar", profile_id: target.id, assigned_to_id: leader_profile.id},
                 actor: leader_user
               )
               |> Ash.create()

      assert task.assigned_to_id == leader_profile.id
    end

    test "a leader cannot assign a task to someone outside their scope" do
      %{leader_user: leader_user, outsider_profile: outsider, target_profile: target} = setup!()

      assert {:error, %Ash.Error.Invalid{}} =
               Activity
               |> Ash.Changeset.for_create(
                 :add_task,
                 %{body: "Visitar", profile_id: target.id, assigned_to_id: outsider.id},
                 actor: leader_user
               )
               |> Ash.create()
    end
  end

  describe "complete + recurrence" do
    test "completing a one-off task does not create a follow-up" do
      %{leader_user: leader_user, target_profile: target} = setup!()

      task =
        Activity
        |> Ash.Changeset.for_create(
          :add_task,
          %{body: "Visitar", due_on: ~D[2026-09-16], profile_id: target.id},
          actor: leader_user
        )
        |> Ash.create!()

      task
      |> Ash.Changeset.for_update(:complete, %{}, actor: leader_user)
      |> Ash.update!()

      assert [completed] =
               Activity
               |> Ash.Query.filter(profile_id == ^target.id)
               |> Ash.read!(actor: leader_user)

      assert completed.status == :done
      assert completed.id == task.id
    end

    test "completing a weekly recurring task regenerates the next one 7 days out" do
      %{leader_user: leader_user, target_profile: target} = setup!()

      task =
        Activity
        |> Ash.Changeset.for_create(
          :add_task,
          %{
            body: "Visitar",
            due_on: ~D[2026-09-16],
            recurrence: :weekly,
            profile_id: target.id
          },
          actor: leader_user
        )
        |> Ash.create!()

      task
      |> Ash.Changeset.for_update(:complete, %{}, actor: leader_user)
      |> Ash.update!()

      rows =
        Activity
        |> Ash.Query.filter(profile_id == ^target.id)
        |> Ash.read!(authorize?: false)

      assert length(rows) == 2
      assert [done] = Enum.filter(rows, &(&1.status == :done))
      assert done.id == task.id

      assert [next] = Enum.filter(rows, &(&1.status == :pending))
      assert next.due_on == ~D[2026-09-23]
      assert next.recurrence == :weekly
      assert next.created_by_id == task.created_by_id
    end
  end

  describe "postpone" do
    test "bumps due_on a week out" do
      %{leader_user: leader_user, target_profile: target} = setup!()

      task =
        Activity
        |> Ash.Changeset.for_create(
          :add_task,
          %{body: "Visitar", due_on: ~D[2026-09-16], profile_id: target.id},
          actor: leader_user
        )
        |> Ash.create!()

      postponed =
        task
        |> Ash.Changeset.for_update(:postpone, %{}, actor: leader_user)
        |> Ash.update!()

      assert postponed.due_on == ~D[2026-09-23]
    end
  end

  describe "destroy" do
    test "the author can destroy their own activity" do
      %{leader_user: leader_user, target_profile: target} = setup!()

      note =
        Activity
        |> Ash.Changeset.for_create(:log, %{kind: :note, body: "Nota", profile_id: target.id},
          actor: leader_user
        )
        |> Ash.create!()

      assert :ok = Ash.destroy(note, actor: leader_user)
    end

    test "a non-author leader (even one who manages the target) cannot destroy it" do
      %{
        leader_user: leader_user,
        sub_leader_user: sub_leader_user,
        target_profile: target
      } = setup!()

      note =
        Activity
        |> Ash.Changeset.for_create(:log, %{kind: :note, body: "Nota", profile_id: target.id},
          actor: leader_user
        )
        |> Ash.create!()

      assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(note, actor: sub_leader_user)
    end

    test "an admin can destroy any activity" do
      %{admin: admin, leader_user: leader_user, target_profile: target} = setup!()

      note =
        Activity
        |> Ash.Changeset.for_create(:log, %{kind: :note, body: "Nota", profile_id: target.id},
          actor: leader_user
        )
        |> Ash.create!()

      assert :ok = Ash.destroy(note, actor: admin)
    end
  end

  describe "participants" do
    test "log with no participant_ids defaults to just the actor" do
      %{leader_user: leader_user, leader_profile: leader_profile, target_profile: target} =
        setup!()

      note =
        Activity
        |> Ash.Changeset.for_create(:log, %{kind: :note, body: "Nota", profile_id: target.id},
          actor: leader_user
        )
        |> Ash.create!()
        |> Ash.load!(:participants, authorize?: false)

      assert [%{id: id}] = note.participants
      assert id == leader_profile.id
    end

    test "a leader can log a visit with a sub-leader as a co-participant" do
      %{
        leader_user: leader_user,
        leader_profile: leader_profile,
        sub_leader_profile: sub_leader,
        target_profile: target
      } = setup!()

      visit =
        Activity
        |> Ash.Changeset.for_create(
          :log,
          %{
            kind: :visit,
            body: "Visita",
            profile_id: target.id,
            participant_ids: [leader_profile.id, sub_leader.id]
          },
          actor: leader_user
        )
        |> Ash.create!()
        |> Ash.load!(:participants, authorize?: false)

      participant_ids = Enum.map(visit.participants, & &1.id) |> Enum.sort()
      assert participant_ids == Enum.sort([leader_profile.id, sub_leader.id])
    end

    test "someone with a login outside the actor's groups can join as a participant" do
      %{leader_user: leader_user, outsider_profile: outsider, target_profile: target} = setup!()

      assert {:ok, visit} =
               Activity
               |> Ash.Changeset.for_create(
                 :log,
                 %{
                   kind: :visit,
                   body: "Visita",
                   profile_id: target.id,
                   participant_ids: [outsider.id]
                 },
                 actor: leader_user
               )
               |> Ash.create(load: [:participants])

      assert outsider.id in Enum.map(visit.participants, & &1.id)
    end

    test "someone without a login outside the actor's scope cannot be a participant" do
      %{leader_user: leader_user, target_profile: target} = setup!()
      no_login = Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Sin acceso"})

      assert {:error, %Ash.Error.Invalid{}} =
               Activity
               |> Ash.Changeset.for_create(
                 :log,
                 %{
                   kind: :visit,
                   body: "Visita",
                   profile_id: target.id,
                   participant_ids: [no_login.id]
                 },
                 actor: leader_user
               )
               |> Ash.create()
    end

    test "add_participant / remove_participant edit the roster after creation" do
      %{
        leader_user: leader_user,
        leader_profile: leader_profile,
        sub_leader_profile: sub_leader,
        target_profile: target
      } = setup!()

      note =
        Activity
        |> Ash.Changeset.for_create(:log, %{kind: :note, body: "Nota", profile_id: target.id},
          actor: leader_user
        )
        |> Ash.create!()

      note
      |> Ash.Changeset.for_update(:add_participant, %{profile_id: sub_leader.id},
        actor: leader_user
      )
      |> Ash.update!()

      with_sub_leader = note |> Ash.load!(:participants, authorize?: false)
      participant_ids = Enum.map(with_sub_leader.participants, & &1.id) |> Enum.sort()
      assert participant_ids == Enum.sort([leader_profile.id, sub_leader.id])

      note
      |> Ash.Changeset.for_update(:remove_participant, %{profile_id: leader_profile.id},
        actor: leader_user
      )
      |> Ash.update!()

      after_removal = note |> Ash.load!(:participants, authorize?: false)
      assert [%{id: id}] = after_removal.participants
      assert id == sub_leader.id
    end

    test "recurrence regenerates the next task with the same participants" do
      %{
        leader_user: leader_user,
        leader_profile: leader_profile,
        sub_leader_profile: sub_leader,
        target_profile: target
      } = setup!()

      task =
        Activity
        |> Ash.Changeset.for_create(
          :add_task,
          %{
            body: "Visitar",
            due_on: ~D[2026-09-16],
            recurrence: :weekly,
            profile_id: target.id,
            participant_ids: [leader_profile.id, sub_leader.id]
          },
          actor: leader_user
        )
        |> Ash.create!()

      task
      |> Ash.Changeset.for_update(:complete, %{}, actor: leader_user)
      |> Ash.update!()

      [next] =
        Activity
        |> Ash.Query.filter(profile_id == ^target.id and status == :pending)
        |> Ash.read!(authorize?: false)
        |> Ash.load!(:participants, authorize?: false)

      participant_ids = Enum.map(next.participants, & &1.id) |> Enum.sort()
      assert participant_ids == Enum.sort([leader_profile.id, sub_leader.id])
    end
  end

  describe "log_handoff" do
    test "always forces kind: :handoff, regardless of what's passed" do
      %{leader_user: leader_user, target_profile: target} = setup!()

      assert {:ok, activity} =
               Activity
               |> Ash.Changeset.for_create(
                 :log_handoff,
                 %{
                   body: "Responsable de seguimiento: sin asignar → Leader",
                   profile_id: target.id
                 },
                 actor: leader_user
               )
               |> Ash.create()

      assert activity.kind == :handoff
      assert activity.status == :done
    end
  end
end
