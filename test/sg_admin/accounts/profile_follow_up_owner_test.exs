defmodule SgAdmin.Accounts.ProfileFollowUpOwnerTest do
  @moduledoc """
  Responsable de seguimiento (`design_handoff_asistencia` ETAPA_9.md §2/§7):
  `Profile.assign_follow_up_owner` — el responsable debe ser el propio actor
  o alguien que gestiona (`Validations.FollowUpOwnerInScope`), y cada cambio
  real autogenera una `Activity{kind: :handoff}` (`Changes.LogFollowUpOwnerChange`).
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

  # leader (group's leader) manages sub_leader and target (both members);
  # outsider belongs to nothing here.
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
          {sub_leader_profile, :sub_leader},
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
      leader_user: leader_user,
      leader_profile: leader_profile,
      sub_leader_user: sub_leader_user,
      sub_leader_profile: sub_leader_profile,
      target_profile: target_profile,
      outsider_user: outsider_user,
      outsider_profile: outsider_profile
    }
  end

  defp handoffs_for(profile_id) do
    Activity
    |> Ash.Query.filter(kind == :handoff and profile_id == ^profile_id)
    |> Ash.read!(authorize?: false)
  end

  test "a leader can assign a sub-leader they manage as follow-up owner, and it's logged" do
    %{leader_user: leader_user, sub_leader_profile: sub_leader, target_profile: target} =
      setup!()

    assert {:ok, updated} =
             target
             |> Ash.Changeset.for_update(
               :assign_follow_up_owner,
               %{follow_up_owner_id: sub_leader.id},
               actor: leader_user
             )
             |> Ash.update()

    assert updated.follow_up_owner_id == sub_leader.id

    assert [handoff] = handoffs_for(target.id)
    assert handoff.body =~ "sin asignar"
    assert handoff.body =~ sub_leader.name
  end

  test "a leader can assign themselves as follow-up owner" do
    %{leader_user: leader_user, leader_profile: leader_profile, target_profile: target} =
      setup!()

    assert {:ok, updated} =
             target
             |> Ash.Changeset.for_update(
               :assign_follow_up_owner,
               %{follow_up_owner_id: leader_profile.id},
               actor: leader_user
             )
             |> Ash.update()

    assert updated.follow_up_owner_id == leader_profile.id
  end

  test "assigning someone outside the actor's scope fails, and nothing is logged" do
    %{leader_user: leader_user, outsider_profile: outsider, target_profile: target} = setup!()

    assert {:error, %Ash.Error.Invalid{}} =
             target
             |> Ash.Changeset.for_update(
               :assign_follow_up_owner,
               %{follow_up_owner_id: outsider.id},
               actor: leader_user
             )
             |> Ash.update()

    assert handoffs_for(target.id) == []
  end

  test "clearing the follow-up owner is always valid and logs the removal" do
    %{leader_user: leader_user, sub_leader_profile: sub_leader, target_profile: target} =
      setup!()

    {:ok, target} =
      target
      |> Ash.Changeset.for_update(:assign_follow_up_owner, %{follow_up_owner_id: sub_leader.id},
        actor: leader_user
      )
      |> Ash.update()

    assert {:ok, updated} =
             target
             |> Ash.Changeset.for_update(:assign_follow_up_owner, %{follow_up_owner_id: nil},
               actor: leader_user
             )
             |> Ash.update()

    assert updated.follow_up_owner_id == nil

    assert [_first, second] = handoffs_for(target.id) |> Enum.sort_by(& &1.inserted_at)
    assert second.body =~ "sin asignar"
  end

  test "reassigning the same owner does not log a second handoff" do
    %{leader_user: leader_user, sub_leader_profile: sub_leader, target_profile: target} =
      setup!()

    {:ok, target} =
      target
      |> Ash.Changeset.for_update(:assign_follow_up_owner, %{follow_up_owner_id: sub_leader.id},
        actor: leader_user
      )
      |> Ash.update()

    assert {:ok, _updated} =
             target
             |> Ash.Changeset.for_update(
               :assign_follow_up_owner,
               %{follow_up_owner_id: sub_leader.id},
               actor: leader_user
             )
             |> Ash.update()

    assert [_single] = handoffs_for(target.id)
  end
end
