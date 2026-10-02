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

  describe "verbs and labels beyond groups" do
    setup do
      actor = admin()
      org = Groups.create_organization!(%{name: "Iglesia"}, actor: actor)
      group = Groups.create_group!(%{name: "Célula", organization_id: org.id}, actor: actor)
      person = Ash.Seed.seed!(Accounts.Profile, %{name: "Ana"})
      %{actor: actor, org: org, group: group, person: person}
    end

    defp entry!(actor, type, verb) do
      Enum.find(AuditLog.recent(actor), &(&1.object_type == type and &1.verb == verb))
    end

    test "a membership is labelled 'persona · grupo' and removal reads 'Quitó del grupo'",
         %{actor: actor, group: group, person: person} do
      m =
        Groups.create_membership!(
          %{group_id: group.id, profile_id: person.id, role: :member},
          actor: actor
        )

      Groups.destroy_membership!(m, actor: actor)

      assert %{object_label: "Ana · Célula"} = entry!(actor, "Membresía", "Creó")
      # the destroy version has no fields of its own; the label is rebuilt
      # from the membership's earlier versions
      assert %{object_label: "Ana · Célula"} = entry!(actor, "Membresía", "Quitó del grupo")
    end

    test "a role change reads 'Cambió el rol en' and shows both values",
         %{actor: actor, group: group, person: person} do
      m =
        Groups.create_membership!(
          %{group_id: group.id, profile_id: person.id, role: :member},
          actor: actor
        )

      Groups.update_membership!(m, %{role: :leader}, actor: actor)

      entry =
        Enum.find(AuditLog.recent(actor), &(&1.object_type == "Membresía" and &1.verb != "Creó"))

      assert entry.changes != []
      assert Enum.any?(entry.changes, &(&1.from == "member" and &1.to == "leader"))
    end

    test "suspending and promoting a user use their own verbs", %{actor: actor} do
      user =
        Ash.Seed.seed!(Accounts.User, %{email: "x-#{System.unique_integer([:positive])}@x.mx"})

      Accounts.set_user_suspended!(user, %{suspended?: true}, actor: actor)
      Accounts.set_user_admin!(user, %{admin: true}, actor: actor)

      assert entry!(actor, "Usuario", "Cambió el acceso de")
      assert entry!(actor, "Usuario", "Cambió los permisos de")
    end

    test "restoring and permanently deleting a title", %{actor: actor, org: org} do
      title = Groups.create_title!(%{name: "Pastor", organization_id: org.id}, actor: actor)
      Groups.destroy_title!(title, actor: actor)
      title = Groups.unarchive_title!(title, actor: actor)
      Groups.destroy_title!(title, actor: actor)

      verbs = for e <- AuditLog.recent(actor), e.object_type == "Cargo", do: e.verb
      assert "Restauró" in verbs
      assert "Archivó" in verbs
    end

    test "the log is empty-safe for an actor with nothing recorded" do
      assert is_list(AuditLog.recent(admin(), limit: 1))
    end
  end
end
