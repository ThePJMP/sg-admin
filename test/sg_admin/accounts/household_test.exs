defmodule SgAdmin.Accounts.HouseholdTest do
  @moduledoc """
  `Household` (`design_handoff_asistencia` ETAPA_9.md §9c): creating one
  requires managing the founding member's groups
  (`Checks.ActorManagesHouseholdMembers`); once it has members, editing it
  requires managing any current member, not just the founder; membership
  itself moves through `Profile.join_household`/`leave_household`.
  Consent: `Profile.set_photo_consent` stamps/clears `photo_consent_at`.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Accounts.{Household, Profile, User}
  alias SgAdmin.Groups.{Group, GroupType, Membership, Organization}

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

  # leader manages sub_leader and both targets (all members); outsider
  # belongs to nothing here.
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
    {_sub_leader_user, sub_leader_profile} = actor_with_profile!("SubLeader")
    {_target_user, target_profile} = actor_with_profile!("Target")
    {_target2_user, target2_profile} = actor_with_profile!("Target2")
    {outsider_user, outsider_profile} = actor_with_profile!("Outsider")

    for {profile, role} <- [
          {leader_profile, :leader},
          {sub_leader_profile, :sub_leader},
          {target_profile, :member},
          {target2_profile, :member}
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
      org_id: org.id,
      leader_user: leader_user,
      leader_profile: leader_profile,
      target_profile: target_profile,
      target2_profile: target2_profile,
      outsider_user: outsider_user,
      outsider_profile: outsider_profile
    }
  end

  describe "create" do
    test "a leader can start a household with a member they manage" do
      %{org_id: org_id, leader_user: leader_user, target_profile: target} = setup!()

      assert {:ok, household} =
               Household
               |> Ash.Changeset.for_create(
                 :create,
                 %{name: "Familia Target", profile_id: target.id, organization_id: org_id},
                 actor: leader_user
               )
               |> Ash.create()

      assert household.name == "Familia Target"

      reloaded = Ash.get!(Profile, target.id, authorize?: false)
      assert reloaded.household_id == household.id
    end

    test "a leader cannot start a household with someone outside their scope" do
      %{org_id: org_id, leader_user: leader_user, outsider_profile: outsider} = setup!()

      assert {:error, %Ash.Error.Forbidden{}} =
               Household
               |> Ash.Changeset.for_create(
                 :create,
                 %{name: "Familia Outsider", profile_id: outsider.id, organization_id: org_id},
                 actor: leader_user
               )
               |> Ash.create()
    end
  end

  describe "update/destroy scope after members exist" do
    test "a leader can rename a household through any of its members" do
      %{
        org_id: org_id,
        leader_user: leader_user,
        target_profile: target,
        target2_profile: target2
      } = setup!()

      household =
        Household
        |> Ash.Changeset.for_create(
          :create,
          %{name: "Familia", profile_id: target.id, organization_id: org_id},
          actor: leader_user
        )
        |> Ash.create!()

      target2
      |> Ash.Changeset.for_update(:join_household, %{household_id: household.id},
        actor: leader_user
      )
      |> Ash.update!()

      assert {:ok, renamed} =
               household
               |> Ash.Changeset.for_update(:update, %{name: "Familia Actualizada"},
                 actor: leader_user
               )
               |> Ash.update()

      assert renamed.name == "Familia Actualizada"
    end

    test "an outsider cannot edit or destroy a household with no members they manage" do
      %{
        org_id: org_id,
        leader_user: leader_user,
        outsider_user: outsider_user,
        target_profile: target
      } = setup!()

      household =
        Household
        |> Ash.Changeset.for_create(
          :create,
          %{name: "Familia", profile_id: target.id, organization_id: org_id},
          actor: leader_user
        )
        |> Ash.create!()

      assert {:error, %Ash.Error.Forbidden{}} =
               household
               |> Ash.Changeset.for_update(:update, %{name: "Hijacked"}, actor: outsider_user)
               |> Ash.update()

      assert {:error, %Ash.Error.Forbidden{}} = Ash.destroy(household, actor: outsider_user)
    end

    test "an admin can always edit or destroy a household" do
      %{org_id: org_id, admin: admin, leader_user: leader_user, target_profile: target} = setup!()

      household =
        Household
        |> Ash.Changeset.for_create(
          :create,
          %{name: "Familia", profile_id: target.id, organization_id: org_id},
          actor: leader_user
        )
        |> Ash.create!()

      assert {:ok, _} =
               household
               |> Ash.Changeset.for_update(:update, %{name: "Renombrada"}, actor: admin)
               |> Ash.update()

      assert :ok = Ash.destroy(household, actor: admin)
    end
  end

  describe "join_household / leave_household" do
    test "leaving clears both household_id and household_role" do
      %{org_id: org_id, leader_user: leader_user, target_profile: target} = setup!()

      household =
        Household
        |> Ash.Changeset.for_create(
          :create,
          %{name: "Familia", profile_id: target.id, organization_id: org_id},
          actor: leader_user
        )
        |> Ash.create!()

      target =
        Ash.get!(Profile, target.id, authorize?: false)
        |> Ash.Changeset.for_update(:join_household, %{household_role: :head}, actor: leader_user)
        |> Ash.update!()

      assert target.household_id == household.id
      assert target.household_role == :head

      left =
        target
        |> Ash.Changeset.for_update(:leave_household, %{}, actor: leader_user)
        |> Ash.update!()

      assert left.household_id == nil
      assert left.household_role == nil
    end
  end

  describe "set_photo_consent" do
    test "granting consent stamps photo_consent_at" do
      %{leader_user: leader_user, target_profile: target} = setup!()

      updated =
        target
        |> Ash.Changeset.for_update(:set_photo_consent, %{photo_consent: true},
          actor: leader_user
        )
        |> Ash.update!()

      assert updated.photo_consent == true
      assert updated.photo_consent_at != nil
    end

    test "withdrawing consent clears photo_consent_at" do
      %{leader_user: leader_user, target_profile: target} = setup!()

      granted =
        target
        |> Ash.Changeset.for_update(:set_photo_consent, %{photo_consent: true},
          actor: leader_user
        )
        |> Ash.update!()

      withdrawn =
        granted
        |> Ash.Changeset.for_update(:set_photo_consent, %{photo_consent: false},
          actor: leader_user
        )
        |> Ash.update!()

      assert withdrawn.photo_consent == false
      assert withdrawn.photo_consent_at == nil
    end
  end
end
