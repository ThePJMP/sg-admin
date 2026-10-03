defmodule SgAdmin.Groups.ActivityAuthorizationTest do
  @moduledoc """
  Negative and positive cases for `Checks.ActorManagesActivityTarget`, the
  policy behind `Activity` create/update: which target FK is set decides which
  scope the actor must lead (profile -> a group the person belongs to, group
  -> the group or an ancestor, event -> its organizing group, none -> personal).
  Also covers `ActorCreatedActivity` on update paths and no-leak across
  sibling branches.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.FollowUp
  alias SgAdmin.Groups
  alias SgAdmin.Groups.Event
  alias SgAdmin.FollowUp.Activity
  import SgAdmin.FollowUpFixtures

  defp profile_user!(name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})
    {user, profile}
  end

  defp log!(actor, attrs) do
    Activity
    |> Ash.Changeset.for_create(:log, Map.merge(%{kind: :note, body: "Nota"}, attrs),
      actor: actor
    )
    |> Ash.create()
  end

  # Two sibling branches under one organization; `boss` leads the parent
  # `norte`, `lider_a` leads `a`, `lider_b` leads `b`.
  defp setup! do
    admin = admin_actor()
    org = create_organization!(admin)
    norte = create_group!(admin, "Norte", org.id)

    a =
      Ash.Seed.seed!(Groups.Group, %{
        name: "A",
        organization_id: org.id,
        parent_id: norte.id
      })

    b =
      Ash.Seed.seed!(Groups.Group, %{
        name: "B",
        organization_id: org.id,
        parent_id: norte.id
      })

    {boss, _} = leader_of!(admin, norte, "Boss")
    {lider_a, _} = leader_of!(admin, a, "Lider A")
    {lider_b, _} = leader_of!(admin, b, "Lider B")
    {_, persona_a} = profile_user!("Persona A")
    add_member!(admin, a, persona_a)

    %{
      admin: admin,
      org: org,
      norte: norte,
      a: a,
      b: b,
      boss: boss,
      lider_a: lider_a,
      lider_b: lider_b,
      persona_a: persona_a
    }
  end

  describe "profile target" do
    test "the leader of the person's group can log, a sibling leader cannot" do
      ctx = setup!()

      assert {:ok, _} = log!(ctx.lider_a, %{profile_id: ctx.persona_a.id})
      assert {:error, %Ash.Error.Forbidden{}} = log!(ctx.lider_b, %{profile_id: ctx.persona_a.id})
    end

    test "a leader of an ancestor group can log" do
      ctx = setup!()
      assert {:ok, _} = log!(ctx.boss, %{profile_id: ctx.persona_a.id})
    end
  end

  describe "group target" do
    test "leader of the group or an ancestor can log, a sibling leader cannot" do
      ctx = setup!()

      assert {:ok, _} = log!(ctx.lider_a, %{group_id: ctx.a.id})
      assert {:ok, _} = log!(ctx.boss, %{group_id: ctx.a.id})
      assert {:error, %Ash.Error.Forbidden{}} = log!(ctx.lider_b, %{group_id: ctx.a.id})
    end

    test "a leader of a child group cannot log against the parent group" do
      ctx = setup!()
      assert {:error, %Ash.Error.Forbidden{}} = log!(ctx.lider_a, %{group_id: ctx.norte.id})
    end
  end

  describe "event target" do
    defp event_in!(group) do
      Ash.Seed.seed!(Event, %{
        title: "Culto",
        group_id: group.id,
        is_recurring?: false,
        date: ~D[2026-10-04]
      })
    end

    test "leader of the organizing group (or an ancestor) can log, a sibling cannot" do
      ctx = setup!()
      event = event_in!(ctx.a)

      assert {:ok, _} = log!(ctx.lider_a, %{event_id: event.id})
      assert {:ok, _} = log!(ctx.boss, %{event_id: event.id})
      assert {:error, %Ash.Error.Forbidden{}} = log!(ctx.lider_b, %{event_id: event.id})
    end

    test "an organization-scoped event (no group) is admin-only" do
      ctx = setup!()

      event =
        Ash.Seed.seed!(Event, %{
          title: "Conferencia",
          organization_id: ctx.org.id,
          is_recurring?: false,
          date: ~D[2026-10-04]
        })

      assert {:error, %Ash.Error.Forbidden{}} = log!(ctx.boss, %{event_id: event.id})
      assert {:ok, _} = log!(ctx.admin, %{event_id: event.id})
    end
  end

  describe "personal activity (no target)" do
    test "any actor with a profile may log their own" do
      ctx = setup!()
      assert {:ok, _} = log!(ctx.lider_b, %{})
    end
  end

  describe "update" do
    test "a leader outside the target's scope cannot complete or postpone the task" do
      ctx = setup!()

      {:ok, task} =
        Activity
        |> Ash.Changeset.for_create(
          :add_task,
          %{body: "Visitar", profile_id: ctx.persona_a.id, assigned_to_id: ctx.persona_a.id},
          actor: ctx.lider_a
        )
        |> Ash.create()

      assert {:error, %Ash.Error.Forbidden{}} =
               FollowUp.complete_activity(task, actor: ctx.lider_b)

      assert {:error, %Ash.Error.Forbidden{}} =
               FollowUp.postpone_activity(task, actor: ctx.lider_b)

      assert {:ok, _} = FollowUp.complete_activity(task, actor: ctx.lider_a)
    end
  end

  describe "actor without a profile" do
    test "a plain user with no profile is rejected on every target" do
      ctx = setup!()
      ghost = Ash.Seed.seed!(User, %{email: "ghost-#{System.unique_integer()}@example.com"})

      assert {:error, %Ash.Error.Forbidden{}} = log!(ghost, %{group_id: ctx.a.id})
      assert {:error, %Ash.Error.Forbidden{}} = log!(ghost, %{profile_id: ctx.persona_a.id})
    end
  end
end
