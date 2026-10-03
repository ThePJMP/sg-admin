defmodule SgAdmin.Groups.EligibleOwnersTest do
  @moduledoc """
  Quién puede ser responsable de un caso (`ETAPA_10.md` §4): solo líderes de
  grupos cuyo tipo tiene `follow_up_assignable?`. Un tipo "Mentoreo" con la
  bandeja apagada no aparece en los selectores ni pasa la validación.
  """
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.Profile
  alias SgAdmin.FollowUp
  alias SgAdmin.Groups.{Group, GroupType}
  alias SgAdmin.FollowUp.EligibleOwners

  defp type!(admin, organization_id, name, settings) do
    GroupType
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, organization_id: organization_id, allow_root?: true, settings: settings},
      actor: admin
    )
    |> Ash.create!()
  end

  defp group_of!(admin, organization_id, name, type) do
    Group
    |> Ash.Changeset.for_create(
      :create,
      %{name: name, organization_id: organization_id, group_type_id: type && type.id},
      actor: admin
    )
    |> Ash.create!()
  end

  defp leader!(admin, group, name) do
    profile = Ash.Seed.seed!(Profile, %{name: name})
    add_member!(admin, group, profile, :leader)
    profile
  end

  setup do
    admin = admin_actor()
    org = create_organization!(admin)
    small = type!(admin, org.id, "Grupo pequeño", %{follow_up_assignable?: true})
    mentoring = type!(admin, org.id, "Mentoreo", %{follow_up_assignable?: false})
    other_settings = type!(admin, org.id, "Sin bandera", %{shows_nested_members?: true})

    %{
      admin: admin,
      org: org,
      small: small,
      mentoring: mentoring,
      other_settings: other_settings
    }
  end

  test "lists leaders of enabled types, untyped groups and types that never set the flag", ctx do
    in_small =
      leader!(ctx.admin, group_of!(ctx.admin, ctx.org.id, "GP1", ctx.small), "Ana Pequeño")

    in_mentoring =
      leader!(ctx.admin, group_of!(ctx.admin, ctx.org.id, "M1", ctx.mentoring), "Beto Mentor")

    untyped = leader!(ctx.admin, group_of!(ctx.admin, ctx.org.id, "Suelto", nil), "Carla Suelta")

    default =
      leader!(
        ctx.admin,
        group_of!(ctx.admin, ctx.org.id, "D1", ctx.other_settings),
        "Dani Default"
      )

    ids = EligibleOwners.list() |> Enum.map(& &1.id)

    assert in_small.id in ids
    assert untyped.id in ids
    assert default.id in ids
    refute in_mentoring.id in ids
  end

  test "a leader of both counts, and the label names only the eligible group", ctx do
    both = Ash.Seed.seed!(Profile, %{name: "Eva Doble"})
    add_member!(ctx.admin, group_of!(ctx.admin, ctx.org.id, "GP1", ctx.small), both, :leader)
    add_member!(ctx.admin, group_of!(ctx.admin, ctx.org.id, "M1", ctx.mentoring), both, :leader)

    assert %{label: "Eva Doble · GP1"} = Enum.find(EligibleOwners.list(), &(&1.id == both.id))
    assert EligibleOwners.eligible?(both.id)
  end

  test "plain members are not eligible, and neither are leaders only of a disabled type", ctx do
    group = group_of!(ctx.admin, ctx.org.id, "GP1", ctx.small)
    member = Ash.Seed.seed!(Profile, %{name: "Solo miembro"})
    add_member!(ctx.admin, group, member)

    mentor =
      leader!(ctx.admin, group_of!(ctx.admin, ctx.org.id, "M1", ctx.mentoring), "Beto Mentor")

    refute EligibleOwners.eligible?(member.id)
    refute EligibleOwners.eligible?(mentor.id)
  end

  test "the case rejects an owner whose only groups are of a disabled type", ctx do
    %{track: track} = track!(ctx.admin, ctx.org.id)

    mentor =
      leader!(ctx.admin, group_of!(ctx.admin, ctx.org.id, "M1", ctx.mentoring), "Beto Mentor")

    person = Ash.Seed.seed!(Profile, %{name: "Ana Nueva"})
    follow_up = open_case!(ctx.admin, track, person)

    assert {:error, %Ash.Error.Invalid{errors: [%{field: :owner_id}]}} =
             FollowUp.assign_case_owner(follow_up, %{owner_id: mentor.id}, actor: ctx.admin)

    small_leader =
      leader!(ctx.admin, group_of!(ctx.admin, ctx.org.id, "GP1", ctx.small), "Ana Pequeño")

    assert {:ok, %{owner_id: owner_id}} =
             FollowUp.assign_case_owner(follow_up, %{owner_id: small_leader.id}, actor: ctx.admin)

    assert owner_id == small_leader.id
  end

  test "an existing owner keeps the case after their type is disabled", ctx do
    %{track: track} = track!(ctx.admin, ctx.org.id)
    group = group_of!(ctx.admin, ctx.org.id, "GP1", ctx.small)
    owner = leader!(ctx.admin, group, "Ana Pequeño")

    follow_up =
      open_case!(ctx.admin, track, Ash.Seed.seed!(Profile, %{name: "Beto Nuevo"}), %{
        owner_id: owner.id
      })

    ctx.small
    |> Ash.Changeset.for_update(:update, %{settings: %{follow_up_assignable?: false}},
      actor: ctx.admin
    )
    |> Ash.update!()

    refute EligibleOwners.eligible?(owner.id)
    assert Ash.get!(FollowUp.FollowUpCase, follow_up.id, authorize?: false).owner_id == owner.id
    # Other edits to the case still work.
    assert {:ok, _} =
             FollowUp.set_case_stage(follow_up, %{stage_id: stage_after(follow_up).id},
               actor: ctx.admin
             )
  end

  defp stage_after(follow_up) do
    FollowUp.list_track_stages!(follow_up.track_id, authorize?: false)
    |> Enum.find(&(&1.id != follow_up.stage_id))
  end
end
