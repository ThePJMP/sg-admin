defmodule SgAdmin.Groups.AuditLogTest do
  @moduledoc """
  Registro de auditoría (`design_handoff_admin` §8, PLAN.md Etapa 9):
  `AuditLog.recent/2` combina las tablas `*_versions`, resuelve nombre y
  actor, reconstruye el valor anterior de cada campo, y omite las líneas de
  cambio en las altas.
  """
  use SgAdmin.DataCase, async: true

  alias SgAdmin.{Accounts, Groups}
  alias SgAdmin.Groups.AuditLog

  defp admin do
    user =
      Ash.Seed.seed!(Accounts.User, %{
        email: "admin-#{System.unique_integer([:positive])}@x.mx",
        admin: true
      })

    Ash.Seed.seed!(Accounts.Profile, %{name: "Admin", user_id: user.id})
    user
  end

  test "records create / update / archive with the actor, and threads the previous value" do
    actor = admin()
    org = Groups.create_organization!(%{name: "Iglesia"}, actor: actor)

    group =
      Groups.create_group!(%{name: "Célula Norte", organization_id: org.id}, actor: actor)

    Groups.update_group!(group, %{name: "Célula Sur"}, actor: actor)
    Groups.destroy_group!(group, actor: actor)

    entries = AuditLog.recent(actor)
    group_entries = Enum.filter(entries, &(&1.object_type == "Grupo"))

    assert [archived, updated, created] = group_entries
    assert Enum.all?(group_entries, &(&1.who == to_string(actor.email)))

    assert created.verb == "Creó"
    assert created.changes == []

    assert updated.verb == "Actualizó"
    assert [%{field: "nombre", from: "Célula Norte", to: "Célula Sur"}] = updated.changes

    assert archived.verb == "Archivó"
    # the archived_at flip is implied by the verb, not shown as a change line
    assert archived.changes == []
    assert archived.object_label == "Célula Sur"
  end

  test "a change made with no actor shows 'Sistema'" do
    actor = admin()
    org = Groups.create_organization!(%{name: "Iglesia"}, actor: actor)
    group = Groups.create_group!(%{name: "G", organization_id: org.id}, actor: actor)

    Groups.update_group!(group, %{name: "G2"}, authorize?: false)

    entry =
      AuditLog.recent(actor)
      |> Enum.find(&(&1.verb == "Actualizó" and &1.object_type == "Grupo"))

    assert entry.who == "Sistema"
  end

  test "the limit option caps the result" do
    actor = admin()
    org = Groups.create_organization!(%{name: "Iglesia"}, actor: actor)

    for i <- 1..5,
        do: Groups.create_group!(%{name: "G#{i}", organization_id: org.id}, actor: actor)

    assert length(AuditLog.recent(actor, limit: 3)) == 3
  end
end
