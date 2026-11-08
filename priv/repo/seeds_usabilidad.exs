# Datos extra para las pruebas de usabilidad (docs/GUION_PRUEBA_USABILIDAD.md).
# Se corre DESPUÉS de seeds.exs; no es idempotente:
#
#     mix usability.reset      # recrea la base y corre los tres seeds (también seeds_taller.exs)
#
# Agrega lo que seeds.exs no cubre:
#   - Laura Mendoza: líder de Zona Centro y coordinadora del proceso de seguimiento
#     (vista de red, lista "¿De qué grupo?", aprobar cierres).
#   - Rosa Medina entra al equipo del proceso con rol Registro (T8).
#   - Grupo Los Olivos pasa de 4 a 10 personas.
#   - Grupo Nuevo Amanecer (5 personas), también de Juan Pérez: T1 usa Los Olivos y
#     T2 ("No hubo reunión") usa Nuevo Amanecer, para que no pisen la misma reunión.
#   - La reunión de la semana actual ya generada, con asistencia sin marcar (T1/T2).
#   - Dos tareas de Juan Pérez, una vencida (T5). Ninguna es sobre María López: T5 pide
#     crear una tarea nueva sobre ella y no debe confundirse con las existentes.
require Ash.Query

alias SgAdmin.Accounts.{Profile, User}
alias SgAdmin.Groups.{Group, Event, Membership}

split_name = fn name ->
  parts = String.split(name, ~r/\s+/, trim: true)

  %{first_name: Enum.join(Enum.drop(parts, -1), " "), paternal_last_name: List.last(parts)}
end

group_named = fn name ->
  Group |> Ash.Query.filter(name == ^name) |> Ash.read_one!(authorize?: false)
end

profile_named = fn name ->
  Profile |> Ash.Query.filter(name == ^name) |> Ash.read_one!(authorize?: false)
end

user_named = fn email ->
  User |> Ash.Query.filter(email == ^email) |> Ash.read_one!(authorize?: false)
end

add_membership = fn group, profile, role ->
  Membership
  |> Ash.Changeset.for_create(
    :create,
    %{profile_id: profile.id, group_id: group.id, role: role},
    authorize?: false
  )
  |> Ash.create!()
end

# --- Laura Mendoza: líder de red ------------------------------------------------
laura_user = Ash.Seed.seed!(User, %{email: "laura.mendoza@example.com"})

laura =
  Profile
  |> Ash.Changeset.for_create(
    :create,
    Map.put(split_name.("Laura Mendoza"), :user_id, laura_user.id),
    authorize?: false
  )
  |> Ash.create!()

add_membership.(group_named.("Zona Centro"), laura, :leader)

# --- Grupo Los Olivos: de 4 a 10 personas ---------------------------------------
olivos = group_named.("Grupo Los Olivos")

for name <- [
      "Sandra Villalobos",
      "Héctor Mena",
      "Patricia Ibarra",
      "Rodrigo Salas",
      "Elena Cruz",
      "Gabriel Navarro"
    ] do
  profile =
    Profile
    |> Ash.Changeset.for_create(:create, split_name.(name), authorize?: false)
    |> Ash.create!()

  add_membership.(olivos, profile, :member)
end

# Un invitado en Los Olivos (F4: se ve en el roster, no cuenta en cifras oficiales,
# se puede convertir a miembro) y el enlace de alta pública del grupo (F13).
guest =
  Profile
  |> Ash.Changeset.for_create(:create, split_name.("Tomás Herrera"), authorize?: false)
  |> Ash.create!()

Membership
|> Ash.Changeset.for_create(
  :create,
  %{profile_id: guest.id, group_id: olivos.id, role: :member, kind: :guest},
  authorize?: false
)
|> Ash.create!()

SgAdmin.Groups.rotate_group_signup_token!(olivos, authorize?: false)

# --- Grupo Nuevo Amanecer: segundo grupo de Juan Pérez (T2) ----------------------
zona_centro = group_named.("Zona Centro")

amanecer =
  Group
  |> Ash.Changeset.for_create(
    :create,
    %{
      name: "Grupo Nuevo Amanecer",
      group_type_id: olivos.group_type_id,
      organization_id: olivos.organization_id,
      parent_id: zona_centro.id
    },
    authorize?: false
  )
  |> Ash.create!()

add_membership.(amanecer, profile_named.("Juan Pérez"), :leader)

for name <- ["Mónica Reyes", "Iván Carrillo", "Daniela Ponce", "Samuel Ortega", "Karla Beltrán"] do
  profile =
    Profile
    |> Ash.Changeset.for_create(:create, split_name.(name), authorize?: false)
    |> Ash.create!()

  add_membership.(amanecer, profile, :member)
end

# --- Reunión de la semana actual (después de agregar a las personas nuevas) ------
small_groups_event =
  Event
  |> Ash.Query.filter(title == "Reunión de Grupos Pequeños")
  |> Ash.read_one!(authorize?: false)

small_groups_event
|> Ash.Changeset.for_update(:generate_meeting, %{week_date: SgAdmin.LocalDate.today()}, authorize?: false)
|> Ash.update!()

# --- Tareas de Juan Pérez (T5) ----------------------------------------------------
juan = user_named.("juan.perez@example.com")
juan_profile = profile_named.("Juan Pérez")
today = SgAdmin.LocalDate.today()

SgAdmin.FollowUp.add_activity_task!(
  %{
    body: "Llevarle el material de la cena a Héctor Mena",
    due_on: Date.add(today, -3),
    profile_id: profile_named.("Héctor Mena").id,
    assigned_to_id: juan_profile.id
  },
  actor: juan,
  authorize?: false
)

SgAdmin.FollowUp.add_activity_task!(
  %{
    body: "Invitar a Ana a la cena del grupo",
    due_on: Date.add(today, 4),
    profile_id: profile_named.("Ana Torres").id,
    assigned_to_id: juan_profile.id
  },
  actor: juan,
  authorize?: false
)

# --- Equipo del proceso de seguimiento (T8, T9, F10) ------------------------------
track =
  SgAdmin.FollowUp.list_follow_up_tracks!(authorize?: false)
  |> Enum.find(&(&1.name == "Nuevo creyente"))

SgAdmin.FollowUp.create_track_team_member!(
  %{track_id: track.id, profile_id: laura.id, role: :coordinator},
  authorize?: false
)

SgAdmin.FollowUp.create_track_team_member!(
  %{track_id: track.id, profile_id: profile_named.("Rosa Medina").id, role: :capture},
  authorize?: false
)

# --- Sugerencias de miembros por aprobar (Hoy > «Por aprobar» de Laura) -------------
# Pendientes a propósito (Ash.Seed se salta member_creation_mode): Laura lidera
# Zona Centro, ancestro de ambos grupos, así que ella puede aprobar y los líderes
# de los grupos no.
for {name, group, days_ago} <- [
      {"Beatriz Montalvo", amanecer, 6},
      {"Óscar Peralta", olivos, 1}
    ] do
  profile =
    Profile
    |> Ash.Changeset.for_create(:create, split_name.(name), authorize?: false)
    |> Ash.create!()

  Ash.Seed.seed!(Membership, %{
    profile_id: profile.id,
    group_id: group.id,
    role: :member,
    approval_status: :pending,
    inserted_at: DateTime.add(DateTime.utc_now(), -days_ago * 86_400, :second)
  })
end

IO.puts("""

Datos de usabilidad listos. Entra por magic link (en dev: /dev/mailbox):

  Líder de célula ............ juan.perez@example.com      T1–T7  (Los Olivos y Nuevo Amanecer)
  Líder de red/coordinación .. laura.mendoza@example.com   T1 (lista de grupos), T9, T10 (Tu equipo), T11 (Por aprobar), aprobar cierres
  Equipo de seguimiento ...... rosa.medina@example.com     T8 (rol Registro)
  Admin ...................... admin@example.com

Nombre para T8 (no existe en los datos): Marcos Díaz. No uses "Pedro": ya hay un Pedro Sánchez.
""")
