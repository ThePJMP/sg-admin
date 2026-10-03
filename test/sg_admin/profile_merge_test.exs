defmodule SgAdmin.ProfileMergeTest do
  @moduledoc """
  Fusión de duplicados (`design_handoff_admin` §6, PLAN.md Etapa 11):
  `SgAdmin.ProfileMerge.run/3` mueve el historial de una ficha a otra, resuelve
  colisiones (misma reunión, mismo grupo) y archiva la origen. Caso simple
  solamente: se bloquea si cualquiera de las dos tiene un `User` vinculado.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Attendance, Group, Meeting, Membership, Organization}

  defp admin do
    user =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: user.id})
    user
  end

  defp org!(actor) do
    Organization
    |> Ash.Changeset.for_create(:create, %{name: "Iglesia"}, actor: actor)
    |> Ash.create!()
  end

  defp group!(actor, org, name) do
    Group
    |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org.id}, actor: actor)
    |> Ash.create!()
  end

  defp attendance!(profile, meeting, status) do
    Ash.Seed.seed!(Attendance, %{
      profile_id: profile.id,
      meeting_id: meeting.id,
      status: status
    })
  end

  test "merges history, resolves collisions, archives the source" do
    admin = admin()
    org = org!(admin)
    g1 = group!(admin, org, "Célula Centro")
    g2 = group!(admin, org, "Mentoría Sofía")

    keep = Ash.Seed.seed!(Profile, %{name: "Sofía Martínez", phone: "5551842773"})
    dup = Ash.Seed.seed!(Profile, %{name: "Sofia Martinez R.", phone: "5551842773"})

    # keep is in g1; dup is in g1 (collision) and g2 (moves over)
    for {profile, group} <- [{keep, g1}, {dup, g1}, {dup, g2}] do
      Ash.Seed.seed!(Membership, %{profile_id: profile.id, group_id: group.id, role: :member})
    end

    shared_meeting = Ash.Seed.seed!(Meeting, %{group_id: g1.id, week_date: ~D[2026-08-24]})
    dup_only_meeting = Ash.Seed.seed!(Meeting, %{group_id: g2.id, week_date: ~D[2026-08-31]})

    attendance!(keep, shared_meeting, :present)
    attendance!(dup, shared_meeting, :justified)
    attendance!(dup, dup_only_meeting, :present)

    assert {:ok, merged} = SgAdmin.ProfileMerge.run(dup, keep.id, actor: admin)
    assert merged.archived_at

    # dup gone from the active list, keep still there
    active = Ash.read!(Profile, actor: admin) |> Enum.map(& &1.id)
    refute dup.id in active
    assert keep.id in active

    # attendances: keep's own + dup's non-colliding one; the shared-meeting
    # collision drops dup's row
    keep_attendances =
      Attendance
      |> Ash.Query.filter(profile_id == ^keep.id)
      |> Ash.read!(authorize?: false)

    assert length(keep_attendances) == 2
    assert Enum.any?(keep_attendances, &(&1.meeting_id == dup_only_meeting.id))

    assert [] ==
             Attendance |> Ash.Query.filter(profile_id == ^dup.id) |> Ash.read!(authorize?: false)

    # memberships: g1 collision resolved, g2 moved over
    keep_groups =
      Membership
      |> Ash.Query.filter(profile_id == ^keep.id)
      |> Ash.read!(authorize?: false)
      |> Enum.map(& &1.group_id)
      |> Enum.sort()

    assert keep_groups == Enum.sort([g1.id, g2.id])
  end

  describe "follow-up cases (ETAPA_10.md §9)" do
    import SgAdmin.FollowUpFixtures,
      only: [track!: 3, open_case!: 3, add_member!: 4, create_group!: 3]

    setup do
      admin = admin()
      org = org!(admin)
      group = create_group!(admin, "Célula", org.id)
      %{admin: admin, org: org, group: group}
    end

    test "the source's cases follow the target; a colliding open case is dropped", ctx do
      %{track: a} = track!(ctx.admin, ctx.org.id, name: "A")
      %{track: b} = track!(ctx.admin, ctx.org.id, name: "B")
      keep = Ash.Seed.seed!(Profile, %{name: "Sofía Martínez"})
      dup = Ash.Seed.seed!(Profile, %{name: "Sofia Martinez R."})

      keep_in_a = open_case!(ctx.admin, a, keep)
      open_case!(ctx.admin, a, dup)
      dup_in_b = open_case!(ctx.admin, b, dup)

      assert {:ok, _} = SgAdmin.ProfileMerge.run(dup, keep.id, actor: ctx.admin)

      cases = SgAdmin.FollowUp.list_follow_up_cases_for_profile!(keep.id, authorize?: false)
      assert Enum.sort(Enum.map(cases, & &1.id)) == Enum.sort([keep_in_a.id, dup_in_b.id])
      assert [] = SgAdmin.FollowUp.list_follow_up_cases_for_profile!(dup.id, authorize?: false)
    end

    test "cases the source owned pass to the target", ctx do
      %{track: track} = track!(ctx.admin, ctx.org.id, [])
      owner = Ash.Seed.seed!(Profile, %{name: "Lider Duplicado"})
      add_member!(ctx.admin, ctx.group, owner, :leader)
      keep = Ash.Seed.seed!(Profile, %{name: "Lider Real"})
      person = Ash.Seed.seed!(Profile, %{name: "Ana"})
      follow_up = open_case!(ctx.admin, track, person)
      SgAdmin.FollowUp.assign_case_owner!(follow_up, %{owner_id: owner.id}, actor: ctx.admin)

      assert {:ok, _} = SgAdmin.ProfileMerge.run(owner, keep.id, actor: ctx.admin)

      assert Ash.get!(SgAdmin.FollowUp.FollowUpCase, follow_up.id, authorize?: false).owner_id ==
               keep.id
    end
  end

  test "blocks the merge when either ficha has a linked user" do
    admin = admin()
    user = Ash.Seed.seed!(User, %{email: "sofia-#{System.unique_integer()}@example.com"})
    keep = Ash.Seed.seed!(Profile, %{name: "Sofía", user_id: user.id})
    dup = Ash.Seed.seed!(Profile, %{name: "Sofia R."})

    assert {:error, %Ash.Error.Invalid{}} =
             SgAdmin.ProfileMerge.run(dup, keep.id, actor: admin)

    # nothing archived
    assert Ash.get!(Profile, dup.id, actor: admin)
  end

  test "a failed merge leaves the source's history where it was" do
    admin = admin()
    org = org!(admin)
    group = group!(admin, org, "Célula Centro")
    user = Ash.Seed.seed!(User, %{email: "sofia-#{System.unique_integer()}@example.com"})
    keep = Ash.Seed.seed!(Profile, %{name: "Sofía", user_id: user.id})
    dup = Ash.Seed.seed!(Profile, %{name: "Sofia R."})

    membership =
      Ash.Seed.seed!(Membership, %{profile_id: dup.id, group_id: group.id, role: :member})

    assert {:error, _} = SgAdmin.ProfileMerge.run(dup, keep.id, actor: admin)

    assert Ash.get!(Membership, membership.id, authorize?: false).profile_id == dup.id
  end

  test "a non-admin cannot merge" do
    non_admin =
      Ash.Seed.seed!(User, %{email: "reg-#{System.unique_integer()}@example.com"})

    keep = Ash.Seed.seed!(Profile, %{name: "A"})
    dup = Ash.Seed.seed!(Profile, %{name: "B"})

    assert {:error, %Ash.Error.Forbidden{}} =
             SgAdmin.ProfileMerge.run(dup, keep.id, actor: non_admin)
  end
end
