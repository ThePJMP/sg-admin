defmodule SgAdmin.Groups.OrganizationSeed do
  @moduledoc """
  Arranque de una iglesia nueva (`design_handoff_asistencia` ETAPA_9.md
  §5g/9e): una `Organization` con un set razonable de `GroupType` y sus
  reglas de nesting, la ruta de seguimiento de `FollowUpSeed` (etapas,
  motivos de cierre, fuentes y requisitos) y dos eventos semanales: la
  reunión de grupos, que define presencia, y la celebración dominical. `AttendanceAlertSettings` no
  necesita fila: son atributos embebidos con defaults en la organización, y
  `Organization.create` ya siembra los motivos de ausencia estándar.

  Reutilizable por `mix sg_admin.seed_org`, seeds y tests. Todo es editable
  después desde `/admin`; los nombres de aquí son solo un punto de partida
  (nada del código ramifica por ellos).

  Como el piloto corre bajo una sola `Organization` (ver
  `Groups.current_organization!/1`, la más antigua), sembrar una segunda no
  la hace visible en la UI.
  """

  alias SgAdmin.Groups
  alias SgAdmin.Groups.{Event, GroupType, GroupTypeNesting}
  alias SgAdmin.FollowUp.FollowUpSeed

  @group_types [
    {"Red",
     %{
       shows_nested_members?: true,
       allow_direct_members?: false,
       follow_up_assignable?: false
     }, true},
    {"Zona",
     %{
       shows_nested_members?: true,
       allow_direct_members?: false,
       follow_up_assignable?: false
     }, false},
    {"Grupo pequeño", %{shows_nested_members?: false, allow_direct_members?: true}, false}
  ]

  @nesting [{"Red", "Zona"}, {"Zona", "Grupo pequeño"}]

  @doc """
  Crea la organización y todo lo anterior. Devuelve
  `%{organization:, group_types: %{name => type}, track:, stages:, closure_reasons:, sources:, criteria:, event:, celebration:}`
  (`event` es la reunión de grupos).
  """
  def seed(name) when is_binary(name) do
    name = String.trim(name)

    if name == "", do: raise(ArgumentError, "el nombre de la iglesia no puede estar vacío")

    org = Groups.create_organization!(%{name: name}, authorize?: false)
    types = create_group_types(org)
    create_nesting(types)

    small_groups = Map.fetch!(types, "Grupo pequeño")
    group_meeting = create_event(org, small_groups)
    celebration = create_celebration(org, small_groups)

    follow_up =
      FollowUpSeed.seed_track(org, celebration: celebration, group_meeting: group_meeting)

    %{
      organization: org,
      group_types: types,
      track: follow_up.track,
      stages: follow_up.stages,
      closure_reasons: follow_up.closure_reasons,
      sources: follow_up.sources,
      criteria: follow_up.criteria,
      event: group_meeting,
      celebration: celebration
    }
  end

  defp create_group_types(org) do
    Map.new(@group_types, fn {name, settings, allow_root?} ->
      type =
        GroupType
        |> Ash.Changeset.for_create(
          :create,
          %{name: name, organization_id: org.id, allow_root?: allow_root?, settings: settings},
          authorize?: false
        )
        |> Ash.create!()

      {name, type}
    end)
  end

  defp create_nesting(types) do
    Enum.each(@nesting, fn {parent, child} ->
      GroupTypeNesting
      |> Ash.Changeset.for_create(
        :create,
        %{parent_type_id: types[parent].id, child_type_id: types[child].id},
        authorize?: false
      )
      |> Ash.create!()
    end)
  end

  defp create_event(org, small_group_type) do
    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        organization_id: org.id,
        title: "Reunión de grupos",
        is_recurring?: true,
        weekday: 3,
        tracks_attendance?: true,
        defines_presence?: true,
        reporting_group_type_id: small_group_type.id
      },
      authorize?: false
    )
    |> Ash.create!()
  end

  # La celebración dominical: de ahí sale la asistencia que el criterio de
  # "asistió a la celebración" lee. No define presencia (eso es del grupo).
  defp create_celebration(org, small_group_type) do
    Event
    |> Ash.Changeset.for_create(
      :create,
      %{
        organization_id: org.id,
        title: "Celebración",
        is_recurring?: true,
        weekday: 7,
        tracks_attendance?: true,
        reporting_group_type_id: small_group_type.id
      },
      authorize?: false
    )
    |> Ash.create!()
  end
end
