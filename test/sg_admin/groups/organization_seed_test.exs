defmodule SgAdmin.Groups.OrganizationSeedTest do
  @moduledoc """
  `mix sg_admin.seed_org` (`design_handoff_asistencia` ETAPA_9.md §9e): deja
  una organización usable de punta a punta — tipos con nesting que permiten
  crear una jerarquía real, etapas del embudo y un evento que define presencia.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.FollowUp

  alias SgAdmin.Groups
  alias SgAdmin.Groups.Group

  test "the seeded route carries its report day, deadlines and per-step tasks" do
    %{track: track, stages: [first, second, third]} =
      Groups.OrganizationSeed.seed("Iglesia Tareas")

    track = Ash.reload!(track, authorize?: false)
    assert track.report_weekday == 4
    assert track.aging_days == 14
    assert Ash.reload!(first, authorize?: false).sla_days == 3

    templates = fn stage ->
      stage.id |> FollowUp.list_stage_task_templates!(authorize?: false) |> Enum.map(& &1.body)
    end

    assert ["Llamar para darle la bienvenida"] == templates.(first)
    assert ["Hacer la primera visita", "Revisar cómo va el seguimiento"] == templates.(second)
    assert ["Confirmar que sigue asistiendo a las clases"] == templates.(third)
  end

  test "a case opened on the seeded route gets the first step's task" do
    %{track: track} = Groups.OrganizationSeed.seed("Iglesia Caso")
    person = Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Ana Nueva"})

    {_user, coordinator} =
      SgAdmin.FollowUpFixtures.team_user!(
        SgAdmin.FollowUpFixtures.admin_actor(),
        track,
        :coordinator
      )

    follow_up =
      FollowUp.open_follow_up_case!(%{profile_id: person.id, track_id: track.id},
        authorize?: false
      )

    assert [%{body: "Llamar para darle la bienvenida", assigned_to_id: assigned}] =
             SgAdmin.FollowUp.list_activities!(
               authorize?: false,
               query: [filter: [follow_up_case_id: follow_up.id, kind: :task]]
             )

    assert assigned == coordinator.id
  end

  test "seeds an organization where a real group hierarchy can be built" do
    %{organization: org, group_types: types, track: track, stages: stages, event: event} =
      Groups.OrganizationSeed.seed("Iglesia Prueba")

    assert track.organization_id == org.id

    # Only the small groups give follow-up; Red and Zona are containers.
    assert types["Grupo pequeño"].settings.follow_up_assignable? != false
    refute types["Red"].settings.follow_up_assignable?
    refute types["Zona"].settings.follow_up_assignable?
    assert Enum.all?(stages, &(&1.track_id == track.id))

    assert Enum.any?(
             FollowUp.list_closure_reasons!(track.id, authorize?: false),
             &(&1.outcome == :success)
           )

    assert org.name == "Iglesia Prueba"
    assert length(stages) == 3
    assert event.defines_presence?
    assert event.tracks_attendance?

    network =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Red 1", organization_id: org.id, group_type_id: types["Red"].id},
        authorize?: false
      )
      |> Ash.create!()

    zone =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Zona 1",
          organization_id: org.id,
          group_type_id: types["Zona"].id,
          parent_id: network.id
        },
        authorize?: false
      )
      |> Ash.create!()

    assert {:ok, _} =
             Group
             |> Ash.Changeset.for_create(
               :create,
               %{
                 name: "Célula 1",
                 organization_id: org.id,
                 group_type_id: types["Grupo pequeño"].id,
                 parent_id: zone.id
               },
               authorize?: false
             )
             |> Ash.create()
  end

  test "rejects a blank name" do
    assert_raise ArgumentError, fn -> Groups.OrganizationSeed.seed("  ") end
  end

  describe "follow-up track (ETAPA_10.md §12)" do
    test "comes with sources, reasons and the closure requirements, wired to the seeded events" do
      %{
        track: track,
        sources: sources,
        criteria: criteria,
        event: group_meeting,
        celebration: celebration
      } = Groups.OrganizationSeed.seed("Iglesia Seguimiento")

      assert ["Celebración", "Tarjeta de visita", "Restauración"] = Enum.map(sources, & &1.name)
      assert Enum.all?(sources, &(&1.track_id == track.id))

      assert [
               {:attendance, true},
               {:attendance, true},
               {:manual_check, true},
               {:activity_count, true},
               {:manual_count, true},
               {:manual_check, false}
             ] = Enum.map(criteria, &{&1.kind, &1.required?})

      [celebration_criterion, group_criterion | _] = criteria
      assert celebration_criterion.params["event_ids"] == [celebration.id]
      assert group_criterion.params["event_ids"] == [group_meeting.id]
      assert celebration.title == "Celebración"
      assert group_meeting.defines_presence?
    end

    test "a case opened on the seeded track can be evaluated and starts in the first stage" do
      %{organization: org, track: track, stages: [first | _], criteria: criteria} =
        Groups.OrganizationSeed.seed("Iglesia Caso")

      person = Ash.Seed.seed!(SgAdmin.Accounts.Profile, %{name: "Ana Nueva"})

      follow_up =
        FollowUp.open_follow_up_case!(%{profile_id: person.id, track_id: track.id},
          authorize?: false
        )

      assert follow_up.stage_id == first.id
      assert org.id == track.organization_id

      results = FollowUp.CaseCriteria.evaluate(follow_up)
      assert length(results) == length(criteria)
      assert {0, 5} = FollowUp.CaseCriteria.required_progress(results)
    end
  end
end
