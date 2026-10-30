defmodule SgAdmin.FollowUp.TargetFeedTest do
  @moduledoc """
  Who sees the activity feed of a group or event: admins and leaders of the
  group or an ancestor, never a sibling branch or a leader of a child.
  """
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.FollowUp.{Activity, TargetFeed}
  alias SgAdmin.Groups.{Event, Group}

  defp log!(actor, attrs) do
    Activity
    |> Ash.Changeset.for_create(:log, Map.merge(%{kind: :note, body: "Nota"}, attrs),
      actor: actor
    )
    |> Ash.create!()
  end

  defp setup! do
    admin = admin_actor()
    org = create_organization!(admin)
    north = create_group!(admin, "Norte", org.id)

    a = Ash.Seed.seed!(Group, %{name: "A", organization_id: org.id, parent_id: north.id})
    b = Ash.Seed.seed!(Group, %{name: "B", organization_id: org.id, parent_id: north.id})

    {boss, _} = leader_of!(admin, north, "Boss")
    {leader_a, _} = leader_of!(admin, a, "Lider A")
    {leader_b, _} = leader_of!(admin, b, "Lider B")

    %{
      admin: admin,
      org: org,
      north: north,
      a: a,
      boss: boss,
      leader_a: leader_a,
      leader_b: leader_b
    }
  end

  describe "for_group/2" do
    test "lists the group's activities newest first for its leader, an ancestor leader and admin" do
      ctx = setup!()
      log!(ctx.leader_a, %{group_id: ctx.a.id, body: "Primera"})
      log!(ctx.leader_a, %{group_id: ctx.a.id, body: "Segunda"})

      for actor <- [ctx.leader_a, ctx.boss, ctx.admin] do
        assert ["Segunda", "Primera"] ==
                 TargetFeed.for_group(ctx.a, actor) |> Enum.map(& &1.body)
      end
    end

    test "is empty for a sibling leader and for a leader of a child" do
      ctx = setup!()
      log!(ctx.leader_a, %{group_id: ctx.a.id})

      assert [] == TargetFeed.for_group(ctx.a, ctx.leader_b)
      assert [] == TargetFeed.for_group(ctx.north, ctx.leader_a)
      refute TargetFeed.visible?(ctx.leader_b, ctx.a.id)
    end

    test "leaves out activities aimed at other groups" do
      ctx = setup!()
      log!(ctx.boss, %{group_id: ctx.north.id, body: "Del padre"})

      assert [] == TargetFeed.for_group(ctx.a, ctx.leader_a)
    end
  end

  describe "for_event/2" do
    test "follows the event's organizing group; org-scoped events are admin-only" do
      ctx = setup!()

      event =
        Ash.Seed.seed!(Event, %{
          title: "Culto",
          group_id: ctx.a.id,
          is_recurring?: false,
          date: ~D[2026-10-04]
        })

      log!(ctx.leader_a, %{event_id: event.id, body: "Salió bien"})

      assert ["Salió bien"] == TargetFeed.for_event(event, ctx.boss) |> Enum.map(& &1.body)
      assert [] == TargetFeed.for_event(event, ctx.leader_b)

      org_event =
        Ash.Seed.seed!(Event, %{
          title: "Congreso",
          organization_id: ctx.org.id,
          is_recurring?: false,
          date: ~D[2026-10-04]
        })

      log!(ctx.admin, %{event_id: org_event.id, body: "Org"})

      assert ["Org"] == TargetFeed.for_event(org_event, ctx.admin) |> Enum.map(& &1.body)
      assert [] == TargetFeed.for_event(org_event, ctx.boss)
    end
  end
end
