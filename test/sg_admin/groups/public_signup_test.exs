defmodule SgAdmin.Groups.PublicSignupTest do
  @moduledoc """
  Alta pública sin login (`design_handoff_asistencia` ETAPA_9.md §4/§5e):
  `Groups.PublicSignup.register/1` (sobre `Profile.create_public_signup`) acepta solo nombre/apellido/teléfono, deriva
  `group_id` de un argumento (nunca del form), crea una
  `Membership{kind: :guest}` en ese grupo (desviación acordada del doc —
  reusa guest tracking para que la persona sea descubrible) y asigna
  `follow_up_owner_id` al único líder activo del grupo, si hay exactamente
  uno.
  """
  use SgAdmin.DataCase, async: true
  require Ash.Query

  alias SgAdmin.Groups.PublicSignup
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

  defp setup_group!(opts \\ []) do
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

    for role <- Keyword.get(opts, :leader_roles, [:leader]) do
      {_user, profile} = actor_with_profile!("Leader-#{role}-#{System.unique_integer()}")

      Membership
      |> Ash.Changeset.for_create(
        :create,
        %{group_id: group.id, profile_id: profile.id, role: role},
        actor: admin
      )
      |> Ash.create!()
    end

    group
  end

  test "creates a Profile with the minimal accepted fields, group_id derived from the argument" do
    group = setup_group!()

    assert {:ok, profile} =
             PublicSignup.register(%{
               first_name: "Visita",
               paternal_last_name: "Nueva",
               phone: "5512345678",
               group_id: group.id
             })

    assert profile.name == "Visita Nueva"
    assert profile.phone == "+525512345678"
  end

  test "rolls the Profile back when a later step fails" do
    missing_group_id = Ash.UUID.generate()

    assert {:error, _} =
             PublicSignup.register(%{
               first_name: "Fantasma",
               paternal_last_name: "Huérfano",
               group_id: missing_group_id
             })

    assert [] =
             Profile
             |> Ash.Query.filter(first_name == "Fantasma")
             |> Ash.read!(authorize?: false)
  end

  test "creates a guest Membership in the token's group" do
    group = setup_group!()

    {:ok, profile} =
      PublicSignup.register(%{
        first_name: "Visita",
        paternal_last_name: "Nueva",
        group_id: group.id
      })

    assert [membership] =
             Membership
             |> Ash.Query.filter(profile_id == ^profile.id)
             |> Ash.read!(authorize?: false)

    assert membership.group_id == group.id
    assert membership.kind == :guest
  end

  test "assigns follow_up_owner_id when exactly one active leader manages the group" do
    group = setup_group!(leader_roles: [:leader])

    {:ok, profile} =
      PublicSignup.register(%{
        first_name: "Visita",
        paternal_last_name: "Nueva",
        group_id: group.id
      })

    profile = Ash.load!(profile, :follow_up_owner, authorize?: false)
    assert profile.follow_up_owner != nil

    assert [handoff] =
             Activity
             |> Ash.Query.filter(kind == :handoff and profile_id == ^profile.id)
             |> Ash.read!(authorize?: false)

    assert handoff.body =~ "sin asignar"
  end

  test "opens a follow-up case in the public-signup track, owned by the sole leader" do
    group = setup_group!(leader_roles: [:leader])
    admin = admin_actor()

    %{track: _other} = SgAdmin.FollowUpFixtures.track!(admin, group.organization_id, name: "Otra")

    %{track: chosen, stages: [first | _]} =
      SgAdmin.FollowUpFixtures.track!(admin, group.organization_id, name: "Visitas")

    SgAdmin.FollowUp.set_public_signup_default!(chosen, actor: admin)

    {:ok, profile} =
      PublicSignup.register(%{
        first_name: "Visita",
        paternal_last_name: "Nueva",
        group_id: group.id
      })

    assert [follow_up] =
             SgAdmin.FollowUp.list_follow_up_cases_for_profile!(profile.id, authorize?: false)

    assert follow_up.track_id == chosen.id
    assert follow_up.stage_id == first.id
    assert follow_up.owner_id

    assert Ash.get!(Profile, profile.id, authorize?: false).follow_up_owner_id ==
             follow_up.owner_id
  end

  test "a sole leader of a type not enabled for follow-up is not made the owner, and the signup still succeeds" do
    group = setup_group!(leader_roles: [:leader])
    admin = admin_actor()

    group.group_type_id
    |> then(&Ash.get!(GroupType, &1, authorize?: false))
    |> Ash.Changeset.for_update(:update, %{settings: %{follow_up_assignable?: false}},
      authorize?: false
    )
    |> Ash.update!()

    %{track: track} = SgAdmin.FollowUpFixtures.track!(admin, group.organization_id)

    assert {:ok, profile} =
             PublicSignup.register(%{
               first_name: "Visita",
               paternal_last_name: "Nueva",
               group_id: group.id
             })

    assert [follow_up] =
             SgAdmin.FollowUp.list_follow_up_cases_for_profile!(profile.id, authorize?: false)

    assert follow_up.track_id == track.id
    assert is_nil(follow_up.owner_id)
  end

  test "a track without stages is skipped, leaving the owner on the profile" do
    group = setup_group!(leader_roles: [:leader])
    admin = admin_actor()

    %{track: empty} = SgAdmin.FollowUpFixtures.track!(admin, group.organization_id, stages: [])
    SgAdmin.FollowUp.set_public_signup_default!(empty, actor: admin)

    {:ok, profile} =
      PublicSignup.register(%{
        first_name: "Visita",
        paternal_last_name: "Nueva",
        group_id: group.id
      })

    assert [] = SgAdmin.FollowUp.list_follow_up_cases_for_profile!(profile.id, authorize?: false)
    assert Ash.get!(Profile, profile.id, authorize?: false).follow_up_owner_id
  end

  test "does not assign a follow-up owner when the group has more than one active leader" do
    group = setup_group!(leader_roles: [:leader, :leader])

    {:ok, profile} =
      PublicSignup.register(%{
        first_name: "Visita",
        paternal_last_name: "Nueva",
        group_id: group.id
      })

    profile = Ash.load!(profile, :follow_up_owner, authorize?: false)
    assert profile.follow_up_owner == nil
  end

  test "with several leaders, the one marked responsible owns the follow-up" do
    group = setup_group!(leader_roles: [:leader, :leader])

    [responsible | _] =
      SgAdmin.Groups.list_group_memberships!(
        authorize?: false,
        query: [filter: [group_id: group.id]]
      )

    SgAdmin.Groups.update_membership!(responsible, %{responsible?: true}, authorize?: false)

    {:ok, profile} =
      PublicSignup.register(%{
        first_name: "Visita",
        paternal_last_name: "Nueva",
        group_id: group.id
      })

    profile = Ash.load!(profile, :follow_up_owner, authorize?: false)
    assert profile.follow_up_owner.id == responsible.profile_id
  end

  test "logs an Activity{kind: :note} when how_did_you_hear is given" do
    group = setup_group!()

    {:ok, profile} =
      PublicSignup.register(%{
        first_name: "Visita",
        paternal_last_name: "Nueva",
        group_id: group.id,
        how_did_you_hear: "Por un amigo"
      })

    assert [note] =
             Activity
             |> Ash.Query.filter(kind == :note and profile_id == ^profile.id)
             |> Ash.read!(authorize?: false)

    assert note.body =~ "Por un amigo"
  end

  test "fails validation with missing required fields" do
    group = setup_group!()

    assert {:error, %Ash.Error.Invalid{}} =
             PublicSignup.register(%{
               first_name: "",
               paternal_last_name: "Nueva",
               group_id: group.id
             })
  end
end
