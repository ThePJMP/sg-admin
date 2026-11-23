defmodule SgAdmin.Groups.Changes.SeedAbsenceReasons do
  @moduledoc """
  Da de alta los cinco motivos de ausencia estándar cuando se crea una
  `Organization` (PLAN.md Etapa 8) — así el bottom sheet de captura y el
  motor de alertas tienen con qué trabajar desde el primer día. El
  administrador los renombra, archiva o cambia `breaks_streak?` después
  desde `/admin/absence-reasons`.

  Los motivos de las organizaciones que ya existían los siembra la migración
  `add_absence_reason_resource`; este change cubre las que se crean después.
  """
  use Ash.Resource.Change

  alias SgAdmin.Groups.AbsenceReason

  @standard ["Enfermedad", "Viaje", "Trabajo o estudio", "Familia", "Otro"]

  @doc "Los motivos estándar que toda organización recibe al crearse."
  def standard_names, do: @standard

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.after_action(changeset, fn _changeset, organization ->
      for name <- @standard do
        AbsenceReason
        |> Ash.Changeset.for_create(
          :create,
          %{name: name, organization_id: organization.id},
          authorize?: false
        )
        |> Ash.create!()
      end

      {:ok, organization}
    end)
  end
end
