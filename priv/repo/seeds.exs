# Script for populating the dev database. Run it as:
#
#     mix run priv/repo/seeds.exs
#
# Creates an admin user (log in via magic link at /auth/user/magic_link,
# same email, no password needed), one Organization with a few GroupTypes
# and nesting rules, and a small Group hierarchy to exercise the new
# dynamic-group-type flow end to end — including two independent root
# "Red" networks that both report into one organization-scoped recurring
# event (see `SgAdmin.Groups.Validations.ExactlyOneScope`), rather than a
# synthetic "Organización" root group.
require Ash.Query

alias SgAdmin.Accounts.{Profile, User}
alias SgAdmin.Groups.{Event, Group, GroupType, GroupTypeNesting, Membership, Organization, Title}

admin_user = Ash.Seed.seed!(User, %{email: "admin@example.com"})
Ash.Seed.seed!(Profile, %{name: "Admin", admin: true, user_id: admin_user.id})

IO.puts("Admin user: admin@example.com (sign in via magic link)")

org =
  Organization
  |> Ash.Changeset.for_create(:create, %{name: "Iglesia Central"}, authorize?: false)
  |> Ash.create!()

type_names = ["Red", "Zona", "Grupo pequeño", "Mentoría"]
root_allowed_names = ["Red"]

type_settings = %{
  "Red" => %{shows_nested_members?: true, allow_direct_members?: false},
  "Zona" => %{shows_nested_members?: true, allow_direct_members?: false},
  "Grupo pequeño" => %{shows_nested_members?: false, allow_direct_members?: true},
  "Mentoría" => %{shows_nested_members?: false, allow_direct_members?: true}
}

types =
  Map.new(type_names, fn name ->
    group_type =
      GroupType
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: name,
          organization_id: org.id,
          allow_root?: name in root_allowed_names,
          settings: Map.fetch!(type_settings, name)
        },
        authorize?: false
      )
      |> Ash.create!()

    {name, group_type}
  end)

title_names = ["Pastor", "Anciano", "Diácono", "Mentor", "Líder"]

Enum.each(title_names, fn name ->
  Title
  |> Ash.Changeset.for_create(:create, %{name: name, organization_id: org.id}, authorize?: false)
  |> Ash.create!()
end)

nesting_rules = [
  {"Red", "Zona"},
  {"Zona", "Grupo pequeño"},
  {"Red", "Mentoría"},
  {"Mentoría", "Mentoría"}
]

Enum.each(nesting_rules, fn {parent_name, child_name} ->
  GroupTypeNesting
  |> Ash.Changeset.for_create(
    :create,
    %{
      parent_type_id: Map.fetch!(types, parent_name).id,
      child_type_id: Map.fetch!(types, child_name).id
    },
    authorize?: false
  )
  |> Ash.create!()
end)

roster_member = fn name ->
  Profile
  |> Ash.Changeset.for_create(:create, %{name: name}, authorize?: false)
  |> Ash.create!()
end

roster_member_with_login = fn name, email ->
  user = Ash.Seed.seed!(User, %{email: email})

  Profile
  |> Ash.Changeset.for_create(:create, %{name: name, user_id: user.id}, authorize?: false)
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

leader_member = fn group, name, email, role ->
  profile = roster_member_with_login.(name, email)

  Membership
  |> Ash.Changeset.for_create(
    :create,
    %{profile_id: profile.id, group_id: group.id, role: role},
    authorize?: false
  )
  |> Ash.create!()

  profile
end

# A mentorship tree nests arbitrarily deep: each leader has `disciples`,
# where every disciple is either a plain name (a rank-and-file member) or
# another `{name, email, disciples}` node — a sub-mentor whose own group
# nests inside the leader's. `build_mentorship` recurses through it top-down
# in one pass, so no member ever needs to be moved between groups after
# creation. A sub-mentor also gets a plain `:member` Membership in their own
# parent's group — same profile, second row — so they show up as a direct
# disciple on their mentor's own attendance card/roster, not just as the
# leader of their own nested one.
build_mentorship = fn build_mentorship, parent_group, {leader_name, leader_email, disciples} ->
  mentoria =
    Group
    |> Ash.Changeset.for_create(
      :create,
      %{
        name: "Mentoría de #{leader_name}",
        group_type_id: Map.fetch!(types, "Mentoría").id,
        organization_id: org.id,
        parent_id: parent_group.id
      },
      authorize?: false
    )
    |> Ash.create!()

  leader_profile = leader_member.(mentoria, leader_name, leader_email, :leader)

  if parent_group.group_type_id == Map.fetch!(types, "Mentoría").id do
    Membership
    |> Ash.Changeset.for_create(
      :create,
      %{profile_id: leader_profile.id, group_id: parent_group.id, role: :member},
      authorize?: false
    )
    |> Ash.create!()
  end

  Enum.each(disciples, fn
    {_sub_leader_name, _sub_leader_email, _sub_disciples} = sub_node ->
      build_mentorship.(build_mentorship, mentoria, sub_node)

    disciple_name when is_binary(disciple_name) ->
      member.(mentoria, disciple_name, :member)
  end)

  mentoria
end

build_mentorship = &build_mentorship.(build_mentorship, &1, &2)

build_network = fn %{
                     network_name: network_name,
                     zone_name: zone_name,
                     small_group_names: small_group_names,
                     mentorship: mentorship,
                     small_group_leads: small_group_leads
                   } ->
  red =
    Group
    |> Ash.Changeset.for_create(
      :create,
      %{
        name: network_name,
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
        name: zone_name,
        group_type_id: Map.fetch!(types, "Zona").id,
        organization_id: org.id,
        parent_id: red.id
      },
      authorize?: false
    )
    |> Ash.create!()

  small_groups =
    Enum.map(small_group_names, fn name ->
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: name,
          group_type_id: Map.fetch!(types, "Grupo pequeño").id,
          organization_id: org.id,
          parent_id: zona.id
        },
        authorize?: false
      )
      |> Ash.create!()
    end)

  mentoria = if mentorship, do: build_mentorship.(red, mentorship)

  Enum.zip(small_groups, small_group_leads)
  |> Enum.each(fn {group, {leader_name, leader_email, members}} ->
    leader_member.(group, leader_name, leader_email, :leader)
    Enum.each(members, fn {name, role} -> member.(group, name, role) end)
  end)

  %{red: red, zona: zona, small_groups: small_groups, mentoria: mentoria}
end

norte =
  build_network.(%{
    network_name: "Red Norte",
    zone_name: "Zona Centro",
    small_group_names: ["Grupo Los Olivos", "Grupo Las Higueras", "Grupo Las Palmeras"],
    mentorship:
      {"Elba Martínez", "elba.martinez@example.com",
       [
         {"Pablo May", "pablo.may@example.com",
          [
            "José López",
            "Abelardo Estrada",
            {"Martín Avelino", "martin.avelino@example.com",
             [
               "Isaí Palma",
               "Yordi Silva",
               "Ángel Olivares",
               "Jay Torres"
             ]}
          ]},
         {"Abraham Medina", "abraham.medina@example.com",
          [
            "Julio Uitzil",
            "David Cetina",
            "Ángel Poot",
            "Irving Chávez",
            {"Eduardo Uc", "eduardo.uc@example.com",
             ["Mario Martínez", "Carlos Hernández", "Obbed Sánchez", "Emanuel Cortínez"]},
            {"Abdías Ricardez", "abdias.ricardez@example.com",
             ["Yaed Briseño", "Ángel Cabrera", "Juan Pablo Puc", "Alex España"]}
          ]}
       ]},
    small_group_leads: [
      {"Juan Pérez", "juan.perez@example.com",
       [{"María López", :sub_leader}, {"Carlos Ramírez", :member}, {"Ana Torres", :member}]},
      {"Pedro Sánchez", "pedro.sanchez@example.com",
       [{"Lucía Fernández", :sub_leader}, {"Miguel Ortiz", :member}]},
      {"Rosa Medina", "rosa.medina@example.com",
       [{"Diego Castro", :sub_leader}, {"Valentina Rojas", :member}]}
    ]
  })

sur =
  build_network.(%{
    network_name: "Red Sur",
    zone_name: "Zona Sur",
    small_group_names: ["Grupo Los Alamos", "Grupo Los Sauces", "Grupo Los Cedros"],
    mentorship: nil,
    small_group_leads: [
      {"Sofía Guzmán", "sofia.guzman@example.com",
       [{"Tomás Bravo", :sub_leader}, {"Isabel Reyes", :member}, {"Nicolás Peña", :member}]},
      {"Ignacio Soto", "ignacio.soto@example.com",
       [{"Renata Duarte", :sub_leader}, {"Felipe Contreras", :member}]},
      {"Paula Aguirre", "paula.aguirre@example.com",
       [{"Joaquín Vidal", :sub_leader}, {"Antonia Cerda", :member}]}
    ]
  })

grupos_pequenos =
  Event
  |> Ash.Changeset.for_create(
    :create,
    %{
      organization_id: org.id,
      title: "Reunión de Grupos Pequeños",
      is_recurring?: true,
      weekday: 3,
      tracks_attendance?: true,
      reporting_group_type_id: Map.fetch!(types, "Grupo pequeño").id
    },
    authorize?: false
  )
  |> Ash.create!()

celebracion =
  Event
  |> Ash.Changeset.for_create(
    :create,
    %{
      organization_id: org.id,
      title: "Celebración",
      is_recurring?: true,
      weekday: 7,
      tracks_attendance?: true,
      allow_visitors?: false,
      reporting_group_type_id: Map.fetch!(types, "Mentoría").id
    },
    authorize?: false
  )
  |> Ash.create!()

tabernaculo_de_oracion =
  Event
  |> Ash.Changeset.for_create(
    :create,
    %{
      organization_id: org.id,
      title: "Tabernáculo de Oración",
      is_recurring?: true,
      weekday: 7,
      time: ~T[05:00:00],
      tracks_attendance?: true,
      reporting_group_type_id: Map.fetch!(types, "Mentoría").id
    },
    authorize?: false
  )
  |> Ash.create!()

IO.puts("""
Seeded:
  Organization: #{org.name}
  Group types: #{Enum.join(type_names, ", ")}
  Cargos: #{Enum.join(title_names, ", ")}
  Nesting rules: Red>Zona, Zona>Grupo pequeño, Red>Mentoría, Mentoría>Mentoría

  #{norte.red.name} > #{norte.zona.name} > #{Enum.map_join(norte.small_groups, ", ", & &1.name)}
  #{norte.red.name} > #{norte.mentoria.name} (ver jerarquía completa de mentoría en la app)

  #{sur.red.name} > #{sur.zona.name} > #{Enum.map_join(sur.small_groups, ", ", & &1.name)}

  Leader logins (magic link at /auth/user/magic_link):
    #{norte.red.name}: juan.perez@example.com, pedro.sanchez@example.com, rosa.medina@example.com, elba.martinez@example.com, pablo.may@example.com, martin.avelino@example.com, abraham.medina@example.com, eduardo.uc@example.com, abdias.ricardez@example.com
    #{sur.red.name}: sofia.guzman@example.com, ignacio.soto@example.com, paula.aguirre@example.com

  Recurring event: #{grupos_pequenos.title} (organization-scoped, every Wednesday)
    Attendance reported by leaders of each Grupo pequeño, rolled up across both independent networks
    Visitor count tracked per group, summed at organization level

  Recurring event: #{celebracion.title} (organization-scoped, every Sunday)
    Attendance reported at Mentoría level
    Visitor count disabled (counted globally, not per group)

  Recurring event: #{tabernaculo_de_oracion.title} (organization-scoped, every Sunday 5am)
    Attendance reported at Mentoría level
    Visitor count disabled (counted globally, not per group)
""")
