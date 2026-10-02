defmodule SgAdmin.Groups.OrganizationSeedTest do
  @moduledoc """
  `mix sg_admin.seed_org` (`design_handoff_asistencia` ETAPA_9.md §9e): deja
  una organización usable de punta a punta — tipos con nesting que permiten
  crear una jerarquía real, etapas del embudo y un evento que define presencia.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.Groups
  alias SgAdmin.Groups.Group

  test "seeds an organization where a real group hierarchy can be built" do
    %{organization: org, group_types: types, stages: stages, event: event} =
      Groups.OrganizationSeed.seed("Iglesia Prueba")

    assert org.name == "Iglesia Prueba"
    assert length(stages) >= 4
    assert event.defines_presence?
    assert event.tracks_attendance?

    red =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{name: "Red 1", organization_id: org.id, group_type_id: types["Red"].id},
        authorize?: false
      )
      |> Ash.create!()

    zona =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Zona 1",
          organization_id: org.id,
          group_type_id: types["Zona"].id,
          parent_id: red.id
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
                 parent_id: zona.id
               },
               authorize?: false
             )
             |> Ash.create()
  end

  test "rejects a blank name" do
    assert_raise ArgumentError, fn -> Groups.OrganizationSeed.seed("  ") end
  end
end
