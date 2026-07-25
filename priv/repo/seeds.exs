# Script for populating the dev database. Run it as:
#
#     mix run priv/repo/seeds.exs
#
# Creates an admin user (log in via magic link at /auth/user/magic_link,
# same email, no password needed), one Organization with a few GroupTypes
# and nesting rules, and a small Group hierarchy to exercise the new
# dynamic-group-type flow end to end.
require Ash.Query

alias SgAdmin.Accounts.{Profile, User}
alias SgAdmin.Groups.{Group, GroupType, GroupTypeNesting, Membership, Organization}

admin_user = Ash.Seed.seed!(User, %{email: "admin@example.com"})
Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: admin_user.id})

IO.puts("Admin user: admin@example.com (sign in via magic link)")

org =
  Organization
  |> Ash.Changeset.for_create(:create, %{name: "Iglesia Central"}, authorize?: false)
  |> Ash.create!()

type_names = ["Red", "Zona", "Grupo pequeño"]
root_allowed_names = ["Red"]

types =
  Map.new(type_names, fn name ->
    group_type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: name,
          organization_id: org.id,
          allow_root?: name in root_allowed_names
        },
        authorize?: false
      )
      |> Ash.create!()

    {name, group_type}
  end)

nesting_rules = [
  {"Red", "Zona"},
  {"Zona", "Grupo pequeño"},
  {"Zona", "Zona"}
]

Enum.each(nesting_rules, fn {parent_name, child_name} ->
  GroupTypeNesting
  |> Ash.Changeset.for_create(
    :create,
    %{parent_type_id: Map.fetch!(types, parent_name).id, child_type_id: Map.fetch!(types, child_name).id},
    authorize?: false
  )
  |> Ash.create!()
end)

red =
  Group
  |> Ash.Changeset.for_create(
    :create,
    %{
      name: "Red Norte",
      group_type_id: Map.fetch!(types, "Red").id,
      organization_id: org.id
    },
    authorize?: false
  )
  |> Ash.create!()

zona =
  Group
  |> Ash.Changeset.for_create(
    :create,
    %{
      name: "Zona Centro",
      group_type_id: Map.fetch!(types, "Zona").id,
      organization_id: org.id,
      parent_id: red.id
    },
    authorize?: false
  )
  |> Ash.create!()

olivos =
  Group
  |> Ash.Changeset.for_create(
    :create,
    %{
      name: "Grupo Los Olivos",
      group_type_id: Map.fetch!(types, "Grupo pequeño").id,
      organization_id: org.id,
      parent_id: zona.id
    },
    authorize?: false
  )
  |> Ash.create!()

roster_member = fn name ->
  Profile
  |> Ash.Changeset.for_create(:create, %{name: name}, authorize?: false)
  |> Ash.create!()
end

member = fn group, name, role ->
  profile = roster_member.(name)

  Membership
  |> Ash.Changeset.for_create(
    :create,
    %{profile_id: profile.id, group_id: group.id, role: role},
    authorize?: false
  )
  |> Ash.create!()

  profile
end

member.(olivos, "Juan Pérez", :leader)
member.(olivos, "María López", :sub_leader)
member.(olivos, "Carlos Ramírez", :member)
member.(olivos, "Ana Torres", :member)

IO.puts("""
Seeded:
  Organization: #{org.name}
  Group types: #{Enum.join(type_names, ", ")}
  Nesting rules: Red>Zona, Zona>Grupo pequeño, Zona>Zona
  Groups: #{red.name} > #{zona.name} > Grupo Los Olivos
  Members: 4 in Grupo Los Olivos (1 leader, 1 sub-leader)
""")
