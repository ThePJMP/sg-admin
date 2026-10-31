defmodule SgAdmin.Groups.MembershipResponsibleTest do
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.Groups.{Group, Membership, Organization}

  setup do
    admin =
      Ash.Seed.seed!(User, %{email: "admin-#{System.unique_integer()}@example.com", admin: true})

    Ash.Seed.seed!(Profile, %{name: "Admin", user_id: admin.id})

    org =
      Organization
      |> Ash.Changeset.for_create(:create, %{name: "Org"}, actor: admin)
      |> Ash.create!()

    group =
      Group
      |> Ash.Changeset.for_create(:create, %{name: "Grupo", organization_id: org.id},
        actor: admin
      )
      |> Ash.create!()

    user = Ash.Seed.seed!(User, %{email: "p-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Ana", user_id: user.id})

    membership =
      Membership
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, profile_id: profile.id, role: :leader, responsible?: true},
        actor: admin
      )
      |> Ash.create!()

    %{admin: admin, membership: membership}
  end

  test "a leader can be responsible", %{membership: membership} do
    assert membership.responsible?
  end

  test "demoting to member clears responsible?, and it stays off if promoted again",
       %{admin: admin, membership: membership} do
    demoted = Ash.update!(membership, %{role: :member}, action: :update, actor: admin)
    refute demoted.responsible?

    promoted = Ash.update!(demoted, %{role: :leader}, action: :update, actor: admin)
    refute promoted.responsible?
  end

  test "a membership created as a member cannot be responsible", %{admin: admin, membership: m} do
    user = Ash.Seed.seed!(User, %{email: "q-#{System.unique_integer()}@example.com"})
    profile = Ash.Seed.seed!(Profile, %{name: "Beto", user_id: user.id})

    member =
      Membership
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: m.group_id, profile_id: profile.id, role: :member, responsible?: true},
        actor: admin
      )
      |> Ash.create!()

    refute member.responsible?
  end
end
