defmodule Mix.Tasks.SgAdmin.SeedOrg do
  @shortdoc "Crea una iglesia lista para usar (tipos de grupo, etapas, evento)"

  @moduledoc """
  Siembra una `Organization` usable de punta a punta
  (`design_handoff_asistencia` ETAPA_9.md §9e):

      mix sg_admin.seed_org "Iglesia Central"

  Crea los tipos de grupo con sus reglas de nesting, las etapas de
  consolidación y un evento semanal de ejemplo — ver
  `SgAdmin.Groups.OrganizationSeed`. Falta crear a la persona admin; para
  eso, `priv/repo/seeds_bare.exs`.
  """
  use Mix.Task

  @impl Mix.Task
  def run([name]) do
    Mix.Task.run("app.start")

    %{organization: org, group_types: types, stages: stages, event: event} =
      SgAdmin.Groups.OrganizationSeed.seed(name)

    Mix.shell().info("""

    Organización «#{org.name}» lista.
      Tipos de grupo: #{types |> Map.keys() |> Enum.sort() |> Enum.join(", ")}
      Etapas:         #{Enum.map_join(stages, " → ", & &1.name)}
      Evento:         #{event.title}
    """)
  end

  def run(_args), do: Mix.raise(~s|Uso: mix sg_admin.seed_org "Nombre de la iglesia"|)
end
