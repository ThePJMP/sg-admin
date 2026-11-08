# Demo para un taller con varios líderes a la vez: cada uno con su cuenta y su
# propio grupo, para que nadie pise los datos de otro. Se corre DESPUÉS de
# seeds.exs y seeds_usabilidad.exs; no es idempotente:
#
#     mix usability.reset                      # recrea la base y corre los tres
#     bin/sg_admin rpc 'IO.inspect(SgAdmin.Release.reset_demo())'   # en prod
#
# Cada líder (`<nombre>.<apellido>@example.com`) lidera «Grupo Taller N» dentro de
# «Zona Taller» (Red Norte) con el mismo reparto de escenarios, con nombres
# distintos en cada grupo:
#   1. una persona con 3 faltas seguidas, sin contacto       -> Alertas (T3, T4)
#   2. una persona con 2 faltas justificadas por enfermedad  -> carril «Seguimiento»
#   3. un invitado                                           -> «Convertir a miembro»
#   4. una tarea vencida y otra próxima sobre la persona 3   -> Pendientes (T5)
#   5. dos personas sin incidencias
# La reunión de esta semana queda generada y sin marcar. Al final imprime la
# tabla «líder -> quién es quién» para repartir en el taller.
require Ash.Query

alias SgAdmin.Accounts.{Profile, User}
alias SgAdmin.Groups.{AbsenceReason, Attendance, Event, Group, Meeting, Membership}

leaders = [
  {"Andrea", "Solís"},
  {"Bernardo", "Cruz"},
  {"Camila", "Ortega"},
  {"Damián", "Herrera"},
  {"Esther", "Molina"},
  {"Fernando", "Gil"},
  {"Gabriela", "Rivas"},
  {"Hugo", "Salinas"},
  {"Ingrid", "Lara"},
  {"Joel", "Navarro"}
]

# Nombres para la gente de los grupos. Las parejas no se repiten mientras haya
# menos de 120 personas y no chocan con las de seeds.exs / seeds_usabilidad.exs.
first_names =
  ~w(Alma Bruno Cecilia Darío Elisa Fabián Gloria Horacio Irene Jaime Karen Leonel Marta Nelson Olga Paulo Rocío Saúl Tania Ulises Vera Wendy Xavier Yolanda)

last_names =
  ~w(Acosta Barrios Campos Duarte Escobar Fuentes Galindo Hidalgo Ibarra Jiménez Lugo Mejía Nieto Osorio Paredes Quintero Rangel Soto Trejo Uribe)

person_name = fn k ->
  "#{Enum.at(first_names, rem(k, 24))} #{Enum.at(last_names, rem(k * 7 + 3, 20))}"
end

split_name = fn name ->
  parts = String.split(name, ~r/\s+/, trim: true)
  %{first_name: Enum.join(Enum.drop(parts, -1), " "), paternal_last_name: List.last(parts)}
end

create_profile = fn name, user_id ->
  attrs = if user_id, do: Map.put(split_name.(name), :user_id, user_id), else: split_name.(name)

  Profile
  |> Ash.Changeset.for_create(:create, attrs, authorize?: false)
  |> Ash.create!()
end

add_membership = fn group, profile, role, kind ->
  Membership
  |> Ash.Changeset.for_create(
    :create,
    %{profile_id: profile.id, group_id: group.id, role: role, kind: kind},
    authorize?: false
  )
  |> Ash.create!()
end

red_norte = Group |> Ash.Query.filter(name == "Red Norte") |> Ash.read_one!(authorize?: false)
zona_centro = Group |> Ash.Query.filter(name == "Zona Centro") |> Ash.read_one!(authorize?: false)
olivos = Group |> Ash.Query.filter(name == "Grupo Los Olivos") |> Ash.read_one!(authorize?: false)

zona_taller =
  Group
  |> Ash.Changeset.for_create(
    :create,
    %{
      name: "Zona Taller",
      group_type_id: zona_centro.group_type_id,
      organization_id: red_norte.organization_id,
      parent_id: red_norte.id
    },
    authorize?: false
  )
  |> Ash.create!()

# --- Supervisor del taller: lidera «Zona Taller» y ve a los 10 líderes ----------
supervisor_user = Ash.Seed.seed!(User, %{email: "supervisor.taller@example.com"})
supervisor = create_profile.("Sara Supervisora", supervisor_user.id)
add_membership.(zona_taller, supervisor, :leader, :member)

# --- Grupos, líderes y gente -----------------------------------------------------
cast =
  leaders
  |> Enum.with_index(1)
  |> Enum.map(fn {{first, last}, n} ->
    email =
      "#{first}.#{last}"
      |> String.downcase()
      |> :unicode.characters_to_nfd_binary()
      |> String.replace(~r/\p{Mn}/u, "")
      |> Kernel.<>("@example.com")

    user = Ash.Seed.seed!(User, %{email: email})
    leader = create_profile.("#{first} #{last}", user.id)

    group =
      Group
      |> Ash.Changeset.for_create(
        :create,
        %{
          name: "Grupo Taller #{n}",
          group_type_id: olivos.group_type_id,
          organization_id: olivos.organization_id,
          parent_id: zona_taller.id
        },
        authorize?: false
      )
      |> Ash.create!()

    add_membership.(group, leader, :leader, :member)

    base = n * 6

    [absent, sick, target, regular_a, regular_b, guest] =
      for i <- 0..5, do: create_profile.(person_name.(base + i), nil)

    for p <- [absent, sick, target, regular_a, regular_b],
        do: add_membership.(group, p, :member, :member)

    add_membership.(group, guest, :member, :guest)

    %{
      n: n,
      email: email,
      leader: leader,
      group: group,
      absent: absent,
      sick: sick,
      target: target,
      regular: [regular_a, regular_b]
    }
  end)

# --- Historial de asistencia (4 semanas) y reunión de la semana --------------------
small_groups_event =
  Event
  |> Ash.Query.filter(title == "Reunión de Grupos Pequeños")
  |> Ash.read_one!(authorize?: false)

illness =
  AbsenceReason
  |> Ash.Query.filter(organization_id == ^red_norte.organization_id and name == "Enfermedad")
  |> Ash.read_one!(authorize?: false)

weeks =
  Date.beginning_of_week(Date.add(SgAdmin.LocalDate.today(), -7))
  |> then(fn base -> for i <- 3..0//-1, do: Date.add(base, -7 * i) end)

meeting_for_week = fn week ->
  small_groups_event
  |> Ash.Changeset.for_update(:generate_meeting, %{week_date: week}, authorize?: false)
  |> Ash.update!()

  Meeting
  |> Ash.Query.filter(
    organization_id == ^red_norte.organization_id and week_date == ^Date.beginning_of_week(week) and
      event_id == ^small_groups_event.id
  )
  |> Ash.read_one!(authorize?: false)
end

mark = fn meeting, profile, attrs ->
  Attendance
  |> Ash.Query.filter(meeting_id == ^meeting.id and profile_id == ^profile.id)
  |> Ash.read_one!(authorize?: false)
  |> Ash.Changeset.for_update(:set_status, attrs, authorize?: false)
  |> Ash.update!()
end

weeks
|> Enum.with_index()
|> Enum.each(fn {week, i} ->
  meeting = meeting_for_week.(week)

  for %{absent: absent, sick: sick, target: target, regular: regular} <- cast do
    # i = 0 es la semana más antigua: la persona con alerta viene la primera y
    # falta las tres siguientes; la enferma falta las dos últimas.
    mark.(meeting, absent, %{status: if(i == 0, do: :present, else: :absent)})

    if i >= 2,
      do: mark.(meeting, sick, %{status: :justified, absence_reason_id: illness.id}),
      else: mark.(meeting, sick, %{status: :present})

    for p <- [target | regular], do: mark.(meeting, p, %{status: :present})
  end
end)

# La reunión de esta semana: generada, sin marcar (los grupos nuevos ya existen).
small_groups_event
|> Ash.Changeset.for_update(:generate_meeting, %{week_date: SgAdmin.LocalDate.today()}, authorize?: false)
|> Ash.update!()

# --- Tareas: una vencida y otra próxima sobre la persona 3 -------------------------
today = SgAdmin.LocalDate.today()

for %{leader: leader, target: target} <- cast do
  SgAdmin.FollowUp.add_activity_task!(
    %{
      body: "Llevarle el material de la cena a #{target.first_name}",
      due_on: Date.add(today, -3),
      profile_id: target.id,
      assigned_to_id: leader.id
    },
    authorize?: false
  )

  SgAdmin.FollowUp.add_activity_task!(
    %{
      body: "Invitar a #{target.first_name} a la cena del grupo",
      due_on: Date.add(today, 4),
      profile_id: target.id,
      assigned_to_id: leader.id
    },
    authorize?: false
  )
end

# Dos sugerencias pendientes (Ash.Seed se salta member_creation_mode) para que la
# supervisora las apruebe desde Hoy > «Por aprobar»; los líderes de grupo no pueden.
for {%{group: group}, name, days_ago} <- [
      {Enum.at(cast, 0), "Pilar Sugerida", 5},
      {Enum.at(cast, 1), "Quique Sugerido", 2}
    ] do
  Ash.Seed.seed!(Membership, %{
    profile_id: create_profile.(name, nil).id,
    group_id: group.id,
    role: :member,
    approval_status: :pending,
    inserted_at: DateTime.add(DateTime.utc_now(), -days_ago * 86_400, :second)
  })
end

rows =
  Enum.map_join(cast, "\n", fn c ->
    "  #{String.pad_leading(Integer.to_string(c.n), 2)} | #{String.pad_trailing(c.email, 34)} | " <>
      "#{String.pad_trailing(c.group.name, 14)} | 3 faltas: #{String.pad_trailing(c.absent.name, 20)} | " <>
      "enferma: #{String.pad_trailing(c.sick.name, 20)} | tareas sobre: #{c.target.name}"
  end)

IO.puts("""

Taller listo: #{length(cast)} líderes, un grupo cada uno en «Zona Taller» (Red Norte).

   # | correo (link mágico)               | grupo          | escenarios
#{rows}

Cada grupo: 1 persona con 3 faltas sin contactar, 1 con 2 faltas justificadas, 1 invitado,
2 personas sin incidencias y 2 tareas (una vencida). La reunión de esta semana está sin marcar.

Supervisora: supervisor.taller@example.com lidera «Zona Taller». En Hoy ve «Tu equipo» (los 10 líderes con
una tarea vencida y sin acciones: «Sin movimiento») y «Por aprobar» (Pilar Sugerida en el grupo 1,
Quique Sugerido en el grupo 2).
""")
