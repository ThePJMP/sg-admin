defmodule SgAdmin.FollowUp.TeamScopeTest do
  @moduledoc """
  A route's team can be scoped by network: a coordinator of one network sees,
  works and gets tasks only for the people of that network; someone serving
  several networks covers the union; a member with no scope covers the whole
  route.
  """
  use SgAdmin.DataCase, async: true

  import SgAdmin.FollowUpFixtures

  alias SgAdmin.Accounts.{Profile, User}
  alias SgAdmin.FollowUp
  alias SgAdmin.FollowUp.CaseInbox
  alias SgAdmin.Groups.Group

  defp user_with_profile!(name) do
    user = Ash.Seed.seed!(User, %{email: "#{name}-#{System.unique_integer()}@example.com"})
    {user, Ash.Seed.seed!(Profile, %{name: name, user_id: user.id})}
  end

  defp team!(admin, track, name, role, scopes) do
    {user, profile} = user_with_profile!(name)

    scopes = if is_list(scopes), do: scopes, else: [scopes]

    for scope <- scopes do
      FollowUp.create_track_team_member!(
        %{
          track_id: track.id,
          profile_id: profile.id,
          role: role,
          scope_group_id: scope && scope.id
        },
        actor: admin
      )
    end

    {user, profile}
  end

  defp setup! do
    admin = admin_actor()
    org = create_organization!(admin)
    neftali = create_group!(admin, "Red Neftalí", org.id)
    efrain = create_group!(admin, "Red Efraín", org.id)

    neftali_group =
      Ash.Seed.seed!(Group, %{name: "Los Olivos", organization_id: org.id, parent_id: neftali.id})

    efrain_group =
      Ash.Seed.seed!(Group, %{name: "Las Palmas", organization_id: org.id, parent_id: efrain.id})

    %{track: track, stages: [initial | _]} = track!(admin, org.id)

    person = fn name, group ->
      profile = Ash.Seed.seed!(Profile, %{name: name})
      add_member!(admin, group, profile)
      profile
    end

    ana = person.("Ana de Neftalí", neftali_group)
    eva = person.("Eva de Efraín", efrain_group)

    %{
      admin: admin,
      org: org,
      track: track,
      initial: initial,
      neftali: neftali,
      efrain: efrain,
      ana_case: open_case!(admin, track, ana),
      eva_case: open_case!(admin, track, eva),
      ana: ana,
      eva: eva
    }
  end

  defp visible_ids(user),
    do: FollowUp.list_open_follow_up_cases!(actor: user) |> MapSet.new(& &1.id)

  test "a network coordinator sees only the cases of their network" do
    ctx = setup!()
    {neftali_coord, _} = team!(ctx.admin, ctx.track, "Coord Neftalí", :coordinator, ctx.neftali)
    {efrain_coord, _} = team!(ctx.admin, ctx.track, "Coord Efraín", :coordinator, ctx.efrain)

    assert visible_ids(neftali_coord) == MapSet.new([ctx.ana_case.id])
    assert visible_ids(efrain_coord) == MapSet.new([ctx.eva_case.id])
  end

  test "someone serving two networks sees both, and a member without scope sees the whole route" do
    ctx = setup!()

    {pastor, _} =
      team!(ctx.admin, ctx.track, "Pastor", :coordinator, [ctx.neftali, ctx.efrain])

    {central, _} = team!(ctx.admin, ctx.track, "Central", :coordinator, nil)

    both = MapSet.new([ctx.ana_case.id, ctx.eva_case.id])
    assert visible_ids(pastor) == both
    assert visible_ids(central) == both
  end

  test "a network coordinator can work their cases but not another network's" do
    ctx = setup!()
    {neftali_coord, _} = team!(ctx.admin, ctx.track, "Coord Neftalí", :coordinator, ctx.neftali)
    [_initial, second] = FollowUp.list_track_stages!(ctx.track.id, actor: ctx.admin)

    assert {:ok, _} =
             FollowUp.set_case_stage(ctx.ana_case, %{stage_id: second.id}, actor: neftali_coord)

    assert {:error, %Ash.Error.Forbidden{}} =
             FollowUp.set_case_stage(ctx.eva_case, %{stage_id: second.id}, actor: neftali_coord)
  end

  test "a capture member opens cases only for people of their network" do
    ctx = setup!()
    {capture, _} = team!(ctx.admin, ctx.track, "Captura Neftalí", :capture, ctx.neftali)

    ana2 = Ash.Seed.seed!(Profile, %{name: "Otra de Neftalí"})

    [neftali_group] =
      Group |> Ash.read!(authorize?: false) |> Enum.filter(&(&1.name == "Los Olivos"))

    add_member!(ctx.admin, neftali_group, ana2)

    eva2 = Ash.Seed.seed!(Profile, %{name: "Otra de Efraín"})

    [efrain_group] =
      Group |> Ash.read!(authorize?: false) |> Enum.filter(&(&1.name == "Las Palmas"))

    add_member!(ctx.admin, efrain_group, eva2)

    assert {:ok, _} =
             FollowUp.open_follow_up_case(%{profile_id: ana2.id, track_id: ctx.track.id},
               actor: capture
             )

    assert {:error, %Ash.Error.Forbidden{}} =
             FollowUp.open_follow_up_case(%{profile_id: eva2.id, track_id: ctx.track.id},
               actor: capture
             )
  end

  test "coordinator tasks of a stage go only to the coordinators covering the person" do
    ctx = setup!()
    {_, neftali_profile} = team!(ctx.admin, ctx.track, "Coord Neftalí", :coordinator, ctx.neftali)
    {_, efrain_profile} = team!(ctx.admin, ctx.track, "Coord Efraín", :coordinator, ctx.efrain)

    {_, pastor_profile} =
      team!(ctx.admin, ctx.track, "Pastor", :coordinator, [ctx.neftali, ctx.efrain])

    {_, central_profile} = team!(ctx.admin, ctx.track, "Central", :coordinator, nil)

    FollowUp.create_stage_task_template!(
      %{stage_id: ctx.initial.id, body: "Asignar responsable", days: 1, assignee: :coordinator},
      actor: ctx.admin
    )

    person = Ash.Seed.seed!(Profile, %{name: "Nueva de Neftalí"})

    [neftali_group] =
      Group |> Ash.read!(authorize?: false) |> Enum.filter(&(&1.name == "Los Olivos"))

    add_member!(ctx.admin, neftali_group, person)
    new_case = open_case!(ctx.admin, ctx.track, person)

    assigned =
      FollowUp.list_activities!(
        authorize?: false,
        query: [filter: [kind: :task, follow_up_case_id: new_case.id]]
      )
      |> Enum.map(& &1.assigned_to_id)
      |> Enum.sort()

    assert assigned ==
             Enum.sort([neftali_profile.id, pastor_profile.id, central_profile.id])

    refute efrain_profile.id in assigned
  end

  test "Hoy's inbox counts only the cases the coordinator covers" do
    ctx = setup!()

    {neftali_coord, neftali_profile} =
      team!(ctx.admin, ctx.track, "Coord Neftalí", :coordinator, ctx.neftali)

    {pastor, pastor_profile} =
      team!(ctx.admin, ctx.track, "Pastor", :coordinator, [ctx.neftali, ctx.efrain])

    assert [%{unassigned: 1}] = CaseInbox.for_actor(neftali_coord, neftali_profile)
    assert [%{unassigned: 2}] = CaseInbox.for_actor(pastor, pastor_profile)
  end

  test "a team member who leads no group can own the cases of their network only" do
    ctx = setup!()
    {_, owner} = team!(ctx.admin, ctx.track, "Equipo Neftalí", :capture, ctx.neftali)

    assert SgAdmin.FollowUp.EligibleOwners.eligible?(owner.id,
             track_id: ctx.track.id,
             person_id: ctx.ana.id
           )

    refute SgAdmin.FollowUp.EligibleOwners.eligible?(owner.id,
             track_id: ctx.track.id,
             person_id: ctx.eva.id
           )

    listed = SgAdmin.FollowUp.EligibleOwners.list(track_id: ctx.track.id, person_id: ctx.ana.id)

    assert %{label: "Equipo Neftalí · Equipo del proceso"} =
             Enum.find(listed, &(&1.id == owner.id))

    assert {:ok, %{owner_id: owner_id}} =
             FollowUp.assign_case_owner(ctx.ana_case, %{owner_id: owner.id}, actor: ctx.admin)

    assert owner_id == owner.id

    assert {:error, %Ash.Error.Invalid{}} =
             FollowUp.assign_case_owner(ctx.eva_case, %{owner_id: owner.id}, actor: ctx.admin)
  end

  test "archiving the network of a scoped member fails closed" do
    ctx = setup!()
    {coord, _} = team!(ctx.admin, ctx.track, "Coord Neftalí", :coordinator, ctx.neftali)
    assert visible_ids(coord) == MapSet.new([ctx.ana_case.id])

    Ash.destroy!(ctx.neftali, authorize?: false)

    assert visible_ids(coord) == MapSet.new()
  end

  test "case checks follow the same scope as their case" do
    ctx = setup!()
    {neftali_coord, _} = team!(ctx.admin, ctx.track, "Coord Neftalí", :coordinator, ctx.neftali)

    criterion =
      FollowUp.create_closure_criterion!(
        %{track_id: ctx.track.id, kind: :manual_check, label: "Visita"},
        actor: ctx.admin
      )

    for follow_up <- [ctx.ana_case, ctx.eva_case] do
      FollowUp.mark_case_check!(
        %{follow_up_case_id: follow_up.id, criterion_id: criterion.id},
        actor: ctx.admin
      )
    end

    case_ids =
      FollowUp.list_case_checks!(actor: neftali_coord)
      |> Enum.map(& &1.follow_up_case_id)

    assert case_ids == [ctx.ana_case.id]
  end
end
