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

alias SgAdmin.Groups.{
  AbsenceReason,
  Attendance,
  Event,
  Group,
  GroupType,
  GroupTypeNesting,
  Meeting,
  Membership,
  Organization,
  Title
}

alias SgAdmin.FollowUp.Activity

# Admin authority lives on User, not Profile (Profile.admin mirrors user.admin).
admin_user = Ash.Seed.seed!(User, %{email: "admin@example.com", admin: true})
Ash.Seed.seed!(Profile, %{name: "Admin", user_id: admin_user.id})

IO.puts("Admin user: admin@example.com (sign in via magic link)")

org =
  Organization
  |> Ash.Changeset.for_create(:create, %{name: "Iglesia Central"}, authorize?: false)
  |> Ash.create!()

type_names = ["Red", "Zona", "Grupo pequeño", "Mentoría"]
root_allowed_names = ["Red"]

# `follow_up_assignable?` = sus líderes pueden ser responsables de un caso de
# seguimiento: solo los grupos pequeños dan seguimiento (Etapa 10).
type_settings = %{
  "Red" => %{
    shows_nested_members?: true,
    allow_direct_members?: false,
    follow_up_assignable?: false
  },
  "Zona" => %{
    shows_nested_members?: true,
    allow_direct_members?: false,
    follow_up_assignable?: false
  },
  "Grupo pequeño" => %{shows_nested_members?: false, allow_direct_members?: true},
  "Mentoría" => %{
    shows_nested_members?: false,
    allow_direct_members?: true,
    follow_up_assignable?: false
  }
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

# The `:create` action composes `name` from the parts and requires a first and
# paternal last name, so split the seed's full name: last word is the paternal
# last name, everything before it is the first name.
split_name = fn name ->
  case String.split(name, ~r/\s+/, trim: true) do
    [single] ->
      %{first_name: single, paternal_last_name: single}

    parts ->
      %{first_name: Enum.join(Enum.drop(parts, -1), " "), paternal_last_name: List.last(parts)}
  end
end

roster_member = fn name ->
  Profile
  |> Ash.Changeset.for_create(:create, split_name.(name), authorize?: false)
  |> Ash.create!()
end

roster_member_with_login = fn name, email ->
  user = Ash.Seed.seed!(User, %{email: email})

  Profile
  |> Ash.Changeset.for_create(:create, Map.put(split_name.(name), :user_id, user.id),
    authorize?: false
  )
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
  mentoring =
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

  leader_profile = leader_member.(mentoring, leader_name, leader_email, :leader)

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
      build_mentorship.(build_mentorship, mentoring, sub_node)

    disciple_name when is_binary(disciple_name) ->
      member.(mentoring, disciple_name, :member)
  end)

  mentoring
end

build_mentorship = &build_mentorship.(build_mentorship, &1, &2)

build_network = fn %{
                     network_name: network_name,
                     zone_name: zone_name,
                     small_group_names: small_group_names,
                     mentorship: mentorship,
                     small_group_leads: small_group_leads
                   } ->
  network =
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

  zone =
    Group
    |> Ash.Changeset.for_create(
      :create,
      %{
        name: zone_name,
        group_type_id: Map.fetch!(types, "Zona").id,
        organization_id: org.id,
        parent_id: network.id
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
          parent_id: zone.id
        },
        authorize?: false
      )
      |> Ash.create!()
    end)

  mentoring = if mentorship, do: build_mentorship.(network, mentorship)

  Enum.zip(small_groups, small_group_leads)
  |> Enum.each(fn {group, {leader_name, leader_email, members}} ->
    leader_member.(group, leader_name, leader_email, :leader)
    Enum.each(members, fn {name, role} -> member.(group, name, role) end)
  end)

  %{network: network, zone: zone, small_groups: small_groups, mentoring: mentoring}
end

north =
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
       [{"María López", :leader}, {"Carlos Ramírez", :member}, {"Ana Torres", :member}]},
      {"Pedro Sánchez", "pedro.sanchez@example.com",
       [{"Lucía Fernández", :leader}, {"Miguel Ortiz", :member}]},
      {"Rosa Medina", "rosa.medina@example.com",
       [{"Diego Castro", :leader}, {"Valentina Rojas", :member}]}
    ]
  })

south =
  build_network.(%{
    network_name: "Red Sur",
    zone_name: "Zona Sur",
    small_group_names: ["Grupo Los Alamos", "Grupo Los Sauces", "Grupo Los Cedros"],
    mentorship: nil,
    small_group_leads: [
      {"Sofía Guzmán", "sofia.guzman@example.com",
       [{"Tomás Bravo", :leader}, {"Isabel Reyes", :member}, {"Nicolás Peña", :member}]},
      {"Ignacio Soto", "ignacio.soto@example.com",
       [{"Renata Duarte", :leader}, {"Felipe Contreras", :member}]},
      {"Paula Aguirre", "paula.aguirre@example.com",
       [{"Joaquín Vidal", :leader}, {"Antonia Cerda", :member}]}
    ]
  })

small_groups_event =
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

celebration =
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

prayer_tabernacle_event =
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

# --- Historial de asistencia + actividades (Etapa 8a): deja Alertas,
# `/profiles/:id` y la fusión de duplicados con datos reales para probar,
# sin tener que capturar semanas a mano ni crear duplicados en la UI.
profile_by_name = fn name ->
  Profile |> Ash.Query.filter(name == ^name) |> Ash.read_one!(authorize?: false)
end

user_by_email = fn email ->
  User |> Ash.Query.filter(email == ^email) |> Ash.read_one!(authorize?: false)
end

reason_names = %{illness: "Enfermedad", travel: "Viaje", work_or_study: "Trabajo o estudio"}

reason_id = fn atom ->
  name = Map.fetch!(reason_names, atom)

  AbsenceReason
  |> Ash.Query.filter(organization_id == ^org.id and name == ^name)
  |> Ash.read_one!(authorize?: false)
  |> Map.fetch!(:id)
end

# Last 4 Wednesdays (grupos_pequenos' weekday), oldest first.
alert_weeks =
  Date.beginning_of_week(Date.add(SgAdmin.LocalDate.today(), -7))
  |> then(fn base -> for i <- 3..0//-1, do: Date.add(base, -7 * i) end)

# Gets-or-creates the org-scoped Meeting for that week and attaches every
# "Grupo pequeño" roster to it, the same way the daily AshOban trigger does.
meeting_for_week = fn week ->
  small_groups_event
  |> Ash.Changeset.for_update(:generate_meeting, %{week_date: week}, authorize?: false)
  |> Ash.update!()

  Meeting
  |> Ash.Query.filter(
    organization_id == ^org.id and week_date == ^Date.beginning_of_week(week) and
      event_id == ^small_groups_event.id
  )
  |> Ash.read_one!(authorize?: false)
end

mark_history = fn profile, statuses ->
  alert_weeks
  |> Enum.zip(statuses)
  |> Enum.each(fn {week, status} ->
    meeting = meeting_for_week.(week)

    attrs =
      case status do
        nil -> nil
        {s, reason} -> %{status: s, absence_reason_id: reason_id.(reason)}
        s -> %{status: s}
      end

    if attrs do
      Attendance
      |> Ash.Query.filter(meeting_id == ^meeting.id and profile_id == ^profile.id)
      |> Ash.read_one!(authorize?: false)
      |> Ash.Changeset.for_update(:set_status, attrs, authorize?: false)
      |> Ash.update!()
    end
  end)
end

carlos = profile_by_name.("Carlos Ramírez")
ana_torres = profile_by_name.("Ana Torres")
miguel = profile_by_name.("Miguel Ortiz")
juan_perez_user = user_by_email.("juan.perez@example.com")
pedro_sanchez_user = user_by_email.("pedro.sanchez@example.com")

# Carlos: 3 ausencias seguidas -> alerta "Se está desconectando", sin
# contacto todavía — para probar el flujo "Registrar contacto" completo
# (abrir el mini-formulario, elegir tipo, guardar, deshacer).
mark_history.(carlos, [:present, :absent, :absent, :absent])

# Miguel: mismo patrón, pero con un contacto reciente ya registrado — para
# ver el chip "ya contactado" al lado del caso pendiente de Carlos.
mark_history.(miguel, [:present, :absent, :absent, :absent])

Activity
|> Ash.Changeset.for_create(
  :log,
  %{kind: :call, body: "Quedamos de vernos el sábado.", profile_id: miguel.id},
  actor: pedro_sanchez_user,
  authorize?: false
)
|> Ash.create!()

# Valentina (grupo de Rosa y Diego): contactada hace 16 días, ANTES de sus tres
# últimas faltas -> la alerta sigue ahí y dice «volvió a faltar. Llamar de
# nuevo.». Como el contacto de Rosa cae fuera de los últimos 14 días, la
# supervisora (Laura) ve a Rosa y a Diego «Sin movimiento».
valentina = profile_by_name.("Valentina Rojas")
rosa_medina_user = user_by_email.("rosa.medina@example.com")
mark_history.(valentina, [:present, :absent, :absent, :absent])

Activity
|> Ash.Changeset.for_create(
  :log,
  %{
    kind: :call,
    outcome: :reached,
    body: "Dijo que ya volvía.",
    occurred_on: Date.add(SgAdmin.LocalDate.today(), -16),
    profile_id: valentina.id
  },
  actor: rosa_medina_user,
  authorize?: false
)
|> Ash.create!()

# Ana: dos ausencias con motivo -> carril "En seguimiento" (no "alerta"
# activa: el líder ya está registrando el motivo cada semana).
mark_history.(ana_torres, [:present, :present, {:justified, :illness}, {:justified, :illness}])

# Nota previa en el timeline de Ana, para ver contenido ya existente además
# de lo que se registre durante la prueba.
Activity
|> Ash.Changeset.for_create(
  :log,
  %{
    kind: :note,
    body: "Cambió de turno en el trabajo; el domingo se le complica.",
    profile_id: ana_torres.id
  },
  actor: juan_perez_user,
  authorize?: false
)
|> Ash.create!()

# Ficha duplicada de Carlos (mismo teléfono) para probar
# /admin/people/merge — trae su propia actividad, así se ve que se
# reasigna al fusionar en vez de perderse.
Ash.Changeset.for_update(carlos, :update, %{phone: "9991234567"}, authorize?: false)
|> Ash.update!()

carlos_duplicate =
  Profile
  |> Ash.Changeset.for_create(
    :create,
    %{first_name: "Carlos", paternal_last_name: "Ramirez", phone: "9991234567"},
    authorize?: false
  )
  |> Ash.create!()

Activity
|> Ash.Changeset.for_create(
  :log,
  %{kind: :note, body: "Ficha duplicada de prueba.", profile_id: carlos_duplicate.id},
  authorize?: false
)
|> Ash.create!()

# --- Seguimiento de nuevos creyentes (Etapa 10): la ruta de arranque de
# `SgAdmin.FollowUp.FollowUpSeed` y cuatro casos para ver el tablero, los
# requisitos y la bandeja "Sin asignar". Carlos y Miguel traen asistencia al
# grupo del historial de arriba, así que su requisito de asistencia sale
# cumplido solo; los demás avances manuales los marcamos aquí.
follow_up =
  SgAdmin.FollowUp.FollowUpSeed.seed_track(org,
    celebration: celebration,
    group_meeting: small_groups_event
  )

[_captured, following, in_classes] = follow_up.stages
source_named = fn name -> Enum.find(follow_up.sources, &(&1.name == name)) end
criterion_labeled = fn label -> Enum.find(follow_up.criteria, &(&1.label == label)) end
ago = fn days -> DateTime.add(DateTime.utc_now(), -days * 86_400, :second) end

open_follow_up = fn name, days_ago, source, attrs ->
  person = profile_by_name.(name)

  SgAdmin.FollowUp.open_follow_up_case!(
    Map.merge(
      %{
        profile_id: person.id,
        track_id: follow_up.track.id,
        source_id: source_named.(source).id,
        opened_at: ago.(days_ago)
      },
      attrs
    ),
    authorize?: false
  )
end

juan_perez = profile_by_name.("Juan Pérez")
pedro_sanchez = profile_by_name.("Pedro Sánchez")

# La coordinación de la ruta aprueba los cierres y recibe las tareas de «para
# la coordinación» y las de un caso sin responsable. Va antes de abrir los
# casos: las tareas se crean al entrar cada caso a su paso.
SgAdmin.FollowUp.create_track_team_member!(
  %{track_id: follow_up.track.id, profile_id: profile_by_name.("Admin").id, role: :coordinator},
  authorize?: false
)

# Sin responsable todavía: cae en "Sin asignar" de la coordinación.
open_follow_up.("Ana Torres", 2, "Tarjeta de visita", %{suggested_owner_id: juan_perez.id})

carlos_case = open_follow_up.("Carlos Ramírez", 35, "Celebración", %{owner_id: juan_perez.id})
SgAdmin.FollowUp.set_case_stage!(carlos_case, %{stage_id: following.id}, authorize?: false)

miguel_case = open_follow_up.("Miguel Ortiz", 35, "Celebración", %{owner_id: pedro_sanchez.id})
SgAdmin.FollowUp.set_case_stage!(miguel_case, %{stage_id: following.id}, authorize?: false)

# En clases: casi todo al día, para ver el contador y el cierre cerca.
isabel_case = open_follow_up.("Isabel Reyes", 56, "Restauración", %{owner_id: pedro_sanchez.id})
SgAdmin.FollowUp.set_case_stage!(isabel_case, %{stage_id: in_classes.id}, authorize?: false)

for label <- ["Asistió a su fiesta de bienvenida", "Asistió a su primera clase"] do
  SgAdmin.FollowUp.mark_case_check!(
    %{follow_up_case_id: isabel_case.id, criterion_id: criterion_labeled.(label).id},
    authorize?: false
  )
end

SgAdmin.FollowUp.mark_case_check!(
  %{
    follow_up_case_id: isabel_case.id,
    criterion_id: criterion_labeled.("Lecciones del Manual de Fundamentos").id,
    value: 5
  },
  authorize?: false
)

SgAdmin.FollowUp.log_activity!(
  %{kind: :visit, body: "Visita en su casa.", profile_id: profile_by_name.("Isabel Reyes").id},
  authorize?: false
)

# Miguel cumple todo lo obligatorio y ya pidió el cierre: la coordinación (Laura,
# Admin) lo ve en «Cierre pendiente de aprobar» para aprobarlo o devolverlo.
# Isabel, en cambio, se queda a medias a propósito (lecciones 5 de 8).
celebration
|> Ash.Changeset.for_update(:generate_meeting, %{week_date: List.last(alert_weeks)},
  authorize?: false
)
|> Ash.update!()

celebration_meeting =
  Meeting
  |> Ash.Query.filter(event_id == ^celebration.id)
  |> Ash.Query.sort(week_date: :desc)
  |> Ash.Query.limit(1)
  |> Ash.read_one!(authorize?: false)

Ash.Seed.seed!(Attendance, %{
  meeting_id: celebration_meeting.id,
  profile_id: miguel.id,
  status: :present
})

for label <- ["Asistió a su fiesta de bienvenida"] do
  SgAdmin.FollowUp.mark_case_check!(
    %{follow_up_case_id: miguel_case.id, criterion_id: criterion_labeled.(label).id},
    authorize?: false
  )
end

SgAdmin.FollowUp.mark_case_check!(
  %{
    follow_up_case_id: miguel_case.id,
    criterion_id: criterion_labeled.("Lecciones del Manual de Fundamentos").id,
    value: 8
  },
  authorize?: false
)

SgAdmin.FollowUp.log_activity!(
  %{kind: :visit, body: "Visita en su casa.", profile_id: miguel.id},
  authorize?: false
)

SgAdmin.FollowUp.propose_case_closure!(miguel_case,
  actor: pedro_sanchez_user,
  authorize?: false
)

# --- Seguimiento de ausencias: la ruta que recibe «Abrir seguimiento» en Alertas
# (la marca `absence_followup?` se elige en /admin/alerts). Pendiente es la
# inicial; Resuelto y Perdido son etapas de salida. Carlos trae su caso abierto.
absence_track =
  SgAdmin.FollowUp.create_follow_up_track!(
    %{name: "Seguimiento de ausencias", organization_id: org.id},
    authorize?: false
  )

[_pending, absence_in_progress | _exits] =
  for {name, kind} <- [
        {"Pendiente", nil},
        {"En proceso", nil},
        {"Resuelto", :done},
        {"Perdido", :lost}
      ] do
    stage =
      SgAdmin.FollowUp.create_consolidation_stage!(
        %{name: name, track_id: absence_track.id},
        authorize?: false
      )

    if kind,
      do: SgAdmin.FollowUp.set_consolidation_stage_kind!(stage, %{kind: kind}, authorize?: false),
      else: stage
  end

SgAdmin.FollowUp.set_absence_followup!(absence_track, authorize?: false)

absence_case =
  SgAdmin.FollowUp.open_follow_up_case!(
    %{
      profile_id: carlos.id,
      track_id: absence_track.id,
      owner_id: juan_perez.id,
      source_note: "Abierto desde Alertas"
    },
    authorize?: false
  )

SgAdmin.FollowUp.set_case_stage!(absence_case, %{stage_id: absence_in_progress.id},
  authorize?: false
)

IO.puts("""
Seeded:
  Organization: #{org.name}
  Group types: #{Enum.join(type_names, ", ")}
  Cargos: #{Enum.join(title_names, ", ")}
  Nesting rules: Red>Zona, Zona>Grupo pequeño, Red>Mentoría, Mentoría>Mentoría

  #{north.network.name} > #{north.zone.name} > #{Enum.map_join(north.small_groups, ", ", & &1.name)}
  #{north.network.name} > #{north.mentoring.name} (ver jerarquía completa de mentoría en la app)

  #{south.network.name} > #{south.zone.name} > #{Enum.map_join(south.small_groups, ", ", & &1.name)}

  Leader logins (magic link at /auth/user/magic_link):
    #{north.network.name}: juan.perez@example.com, pedro.sanchez@example.com, rosa.medina@example.com, elba.martinez@example.com, pablo.may@example.com, martin.avelino@example.com, abraham.medina@example.com, eduardo.uc@example.com, abdias.ricardez@example.com
    #{south.network.name}: sofia.guzman@example.com, ignacio.soto@example.com, paula.aguirre@example.com

  Recurring event: #{small_groups_event.title} (organization-scoped, every Wednesday)
    Attendance reported by leaders of each Grupo pequeño, rolled up across both independent networks
    Visitor count tracked per group, summed at organization level

  Recurring event: #{celebration.title} (organization-scoped, every Sunday)
    Attendance reported at Mentoría level
    Visitor count disabled (counted globally, not per group)

  Recurring event: #{prayer_tabernacle_event.title} (organization-scoped, every Sunday 5am)
    Attendance reported at Mentoría level
    Visitor count disabled (counted globally, not per group)

  Seguimiento de nuevos creyentes (Etapa 10): ruta «#{follow_up.track.name}»
    Etapas: #{Enum.map_join(follow_up.stages, " → ", & &1.name)}
    Requisitos: #{Enum.map_join(follow_up.criteria, "; ", & &1.label)}
    Casos: Ana Torres (Sin asignar, sugerido Juan Pérez), Carlos Ramírez (Juan
    Pérez) y Miguel Ortiz (Pedro Sánchez) en seguimiento, Isabel Reyes (Pedro
    Sánchez) en clases. Coordinación: Admin (agrega más en /admin/consolidation).
    Ruta «#{absence_track.name}» (la de «Abrir seguimiento» en Alertas): caso de
    Carlos Ramírez en «En proceso».

  Etapa 8a test data (log in as juan.perez@example.com, leads Grupo Los Olivos
  and Grupo Las Higueras, /alerts):
    Carlos Ramírez — 3 ausencias seguidas, SIN contactar todavía. Prueba
      "Registrar contacto" completo: abrir el formulario, elegir tipo,
      guardar, deshacer.
    Miguel Ortiz — mismo patrón, YA contactado (Activity kind: :call por
      Pedro Sánchez). Verifica el chip y que no ofrezca "Registrar contacto".
    Valentina Rojas (grupo de Rosa Medina y Diego Castro) — 3 faltas DESPUÉS de
      un contacto de hace 16 días: la alerta dice «volvió a faltar». Laura Mendoza
      ve a Rosa y a Diego «Sin movimiento» en «Tu equipo».
    Ana Torres — 2 ausencias con motivo ("Enfermedad"): carril "En
      seguimiento", no alerta activa. Ya tiene una nota previa en su timeline
      (/profiles/#{ana_torres.id}) para ver contenido migrado + nuevo mezclado.
    Carlos Ramirez (ficha duplicada, mismo teléfono que Carlos Ramírez) —
      aparece con la insignia "Duplicado" en /admin/people; trae su propia
      nota para verificar que se reasigna al fusionar, no se pierde.
""")
