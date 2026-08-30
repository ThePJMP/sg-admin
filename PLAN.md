# PLAN.md — Gestión de Grupos Pequeños (Prototipo → CMS de iglesia)

## Objetivo

Primer prototipo funcional para gestionar la jerarquía de grupos de una iglesia con foco en
**tomar asistencia semanal** y que encargados puedan ver un dashboard comparativo.

Interfaz: Phoenix LiveView. La API JSON:API (`ash_json_api_router.ex`) queda disponible pero
fuera de alcance de este entregable.

---

## Modelo de dominio (estado actual)

### Dominio `SgAdmin.Accounts`

**`User`** — autenticación via magic link (`AshAuthentication`). Solo tiene `:email`.

**`Profile`** (1:1 con `User`)
- `name` (string, requerido)
- `phone` (string, opcional)
- `admin?` (boolean) — acceso total sin tabla de asignación
- `belongs_to :user`

### Dominio `SgAdmin.Groups`

**`Organization`**
- `name` (string, requerido)
- Raíz de toda la jerarquía. Hoy existe una sola fila.
- No usa multitenancy de Ash todavía (postergar hasta conocer el caso real).

**`GroupType`** (por `Organization`, admin-defined)
- `name` (string, requerido) — p.ej. "Red", "Zona", "Grupo Pequeño", "Ministerio"
- `allow_root?` (boolean) — si puede ser hijo directo de `Organization` sin padre
- `settings` (embedded `GroupTypeSettings`):
  - `shows_nested_members?` — el roster incluye miembros de subgrupos recursivamente
  - `allow_direct_members?` — si se puede agregar miembros directos (oculta el botón si false)
- Nesting permitido entre tipos vía `GroupTypeNesting` (`parent_type_id`, `child_type_id`)
- Identidad única `[:organization_id, :name]`

**`Group`** (auto-referencial, reemplaza `Network`/`Zone`/`Activity`)
- `name` (string, requerido)
- `belongs_to :group_type` (requerido)
- `belongs_to :organization` (requerido)
- `belongs_to :parent, Group` (nullable — raíz si nil)
- `has_many :memberships`
- `has_many :meetings` (via `group_id`)
- `has_many :events` (via `group_id`)
- Nesting arbitrario: la profundidad la dicta el dato, no código fijo
- Validación `GroupTypeAllowedUnderParent` en create/update

**`Membership`** (reemplaza `Member`, `GroupLeader`, `NetworkLeader`, `ZoneLeader`)
- `role` (atom: `:member | :sub_leader | :leader | :coordinator`)
- `active` (boolean, default true)
- `belongs_to :profile`
- `belongs_to :group`
- Identidad única `[:profile_id, :group_id]` — rol único por persona/grupo, se cambia con `:update`
- Roles `:leader`, `:sub_leader` y `:coordinator` dan autorización de gestión sobre el grupo y sus ancestros

**`Event`** (reemplaza `EventSchedule`)
- Scoped a `Group` XOR `Organization` (validación `ExactlyOneScope`)
- `title` (string)
- `is_recurring?` (boolean) — si recurrente: `weekday`; si puntual: `date`/`time`
- `active?` (boolean)
- `tracks_attendance?` (boolean) — si genera `Meeting`s automáticamente
- `allow_visitors?` (boolean) — si los líderes ven/editan `visitor_count` por grupo
- Cuando `tracks_attendance?: true`, al menos uno de:
  - `reporting_group_type_id` — todos los grupos descendientes de ese tipo contribuyen su roster
  - `reporting_title_id` + `reporting_title_scope_group_id` — todos los perfiles con ese `Title` en ese scope
- Trigger diario (`AshOban`) para eventos recurrentes activos: get-or-creates la `Meeting` de la semana
- Scoped a `Organization`: agrega asistencia de todos los grupos descendientes (ej. 20 redes reportando a "Culto")
- Restricción create/update/destroy a coordinadores (`:coordinator` role via `ActorManagesGroupRecursively`)

**`Meeting`** (reunión semanal)
- Scoped a `Group` XOR `Organization` (validación `ExactlyOneScope`)
- `week_date` (date, requerido) — lunes ISO de la semana
- `event_id` (nullable FK a `Event`) — nil para reuniones ad-hoc de un grupo
- `notes` (string, opcional)
- Identidad única: `[:group_id, :week_date, :event_id]` (con `nils_distinct?: false`) o
  `[:organization_id, :week_date, :event_id]`
- Al crear una `Meeting` con `group_id`, se auto-adjunta su propio grupo como `MeetingAttendanceGroup`
- Org-scoped meetings: sin grupo propio, la asistencia viene 100% de grupos adjuntados externamente

**`MeetingAttendanceGroup`** (join: `Meeting` ↔ `Group` como fuente de asistencia)
- `visitor_count` (integer, default 0) — conteo de visitas por grupo
- Al crear uno, genera `Attendance` para cada `Membership` activo del grupo
- Autorización: gestiona el grupo organizador de la `Meeting` (no el grupo adjuntado)
- Update de `visitor_count`: autoriza basándose en el `group_id` del propio MAG

**`MeetingAttendanceTitle`** (join: `Meeting` ↔ `Title` @ scope)
- `title_id` + `scope_group_id` — todos los `ProfileTitle` que hacen match generan `Attendance`
- Permite incluir un cargo transversal ("Anciano") en una reunión sin crear un grupo para ello
- Misma autorización que `MeetingAttendanceGroup` (vía grupo organizador)

**`Attendance`** (presencia de un `Profile` en una `Meeting`)
- `profile_id` (directo — no `membership_id`, para que funcione con `MeetingAttendanceTitle` también)
- `status` (atom: `:unmarked | :present | :absent | :justified`, default `:unmarked`)
- `absence_reason` (atom, nullable)
- `absence_reason_note` (string, nullable)
- `source_meeting_attendance_group_id` XOR `source_meeting_attendance_title_id` — de cuál roster vino
- Identidad única `[:meeting_id, :profile_id]`
- Rows creadas automáticamente al adjuntar un grupo o título; la pantalla solo las actualiza

**`Title`** (cargo eclesiástico transversal, por `Organization`)
- `name` (string) — p.ej. "Anciano", "Diácono"
- Independiente de `Membership.role`; una persona puede tener ambos en ámbitos distintos
- Identidad única `[:organization_id, :name]`

**`ProfileTitle`** (grant de `Title` a `Profile`)
- `scope_group_id` (nullable) — nil = cargo a nivel org; con valor = cargo en ese `Group`
- El mismo `Profile` puede tener el mismo `Title` en múltiples scopes (ver `unique_profile_title_scope`)

---

## Autorización

`SgAdmin.Groups.Checks.ActorManagesGroupRecursively` (reemplaza `ActorManagesVia`):
- Recorre la cadena `parent_id` del `Group` recursivamente (máx. 10 saltos)
- Verdadero si el actor tiene `Membership` con role en `[:leader, :sub_leader, :coordinator]`
  en ese grupo o en algún ancestro
- Opción `:roles` para restringir (ej. `roles: [:coordinator]` para crear/editar `Event`)
- Para `MeetingAttendanceGroup`/`MeetingAttendanceTitle`: resuelve el grupo via `meeting.group_id`
  (autoriza al organizador, no a quien se adjunta)
- Para `Attendance`: también autoriza al líder del grupo fuente de la fila, y al líder de cualquier
  otro grupo adjuntado a la misma meeting que comparta al profile (para evitar el caso del mentor
  en dos grupos adjuntados cuya fila fue creada por el otro grupo)
- Para `Event`/`Meeting` org-scoped (`group_id: nil`): resuelve a nil → cae en bypass `ActorIsAdmin`
- `ActorIsAdmin` (bypass): `Profile.admin? == true` → acceso total

---

## Flujos LiveView (estado actual)

| Ruta | LiveView | Quién accede |
|------|----------|--------------|
| `/` | `HomeLive` | Cualquier auth — selector de grupos del actor |
| `/onboarding` | `OnboardingLive` | Actor sin Profile — forzado antes de continuar |
| `/events/:event_id/attendance` | `AttendanceLive` | Líder del grupo organizador |
| `/groups/:id/attendance` | `GroupAttendanceLive` | Líder del grupo (reunión ad-hoc) |
| `/groups/:id/members` | `MembersLive` | Líder del grupo — CRUD de membresías |
| `/groups/:id/children` | `GroupChildrenDashboardLive` | Cualquier auth — dashboard de subgrupos |
| `/events/:id/dashboard` | `EventDashboardLive` | Cualquier auth — dashboard por evento |
| `/admin/users` | `AdminUsersLive` | Solo admin |
| `/admin/users/:id` | `AdminUserLive` | Solo admin — editar Profile, Memberships, Titles |
| `/admin/catalog` | `AdminCatalogLive` | Solo admin — CRUD de Groups/Organization |
| `/admin/catalog/:type/:id` | `AdminCatalogLive` (show) | Solo admin |
| `/admin/group-types/:organization_id` | `AdminGroupTypesLive` | Solo admin — CRUD de GroupType + nesting |
| `/admin/titles/organization/:organization_id` | `AdminTitlesLive` | Solo admin — CRUD de Title |
| `/admin/titles/:id` | `AdminTitleLive` | Solo admin — asignación de ProfileTitle |

---

## Estrategia de testing

- **Characterization tests** sobre `User`/`Accounts` antes de extenderlo (fijan comportamiento previo).
- **Policies de jerarquía**: tests por rol confirmando acceso y ausencia de fugas entre ramas hermanas.
- **Reglas de negocio**: `get_or_create_current`, generación automática de `Attendance`, identidades únicas.
- **LiveView**: test automatizado para el flujo crítico (tomar asistencia); resto, prueba manual.
- Disciplina: tests en verde antes de avanzar al siguiente paso; revertir si quedan en rojo.

---

## Plan de implementación

### Prototipo inicial (completado)

1. ✅ `Profile` + extensión de `Accounts`.
2. ✅ Dominio `SgAdmin.Groups`: `Network`, `Zone`, `Group`, `Member` (CRUD básico).
3. ✅ Tablas join de liderazgo: `NetworkLeader`, `ZoneLeader`, `GroupLeader`.
4. ✅ Políticas Ash de jerarquía: `ActorManagesVia` parametrizado (cascada red → zona → grupo).
5. ✅ `Meeting` + `Attendance`: identidades únicas, generación automática de asistencias,
   `get_or_create_current`.
6. ✅ LiveView: tomar asistencia (`/groups/:id/attendance`), `HomeLive`, `OnboardingLive`,
   `on_mount :ensure_profile`. Fix policy para acción genérica `get_or_create_current` vía
   `ActorManagesGroupArgument`.
7. ✅ LiveView: CRUD de miembros (`/groups/:id/members`). Code interfaces con `group_id` fijo;
   `as:` en `for_create`/`for_update` (no en `to_form`). Test LiveView para políticas de escritura.
8. ✅ LiveView: administración de usuarios y liderazgo (`/admin/users`). Fix policy `Profile`:
   `bypass ActorIsAdmin` para edición de perfil ajeno. `User.read` requiere `authorize?: false`
   para cargar email.
9. ✅ LiveView: dashboard de % asistencia por zona/red (`/zones/:id`, `/networks/:id`).
   `AttendanceReport` como módulo plano. `Enum.sort_by(&.week_date, Date)` para ordenar `Date`.
10. ✅ LiveView: administración de catálogo (`/admin/catalog`). `<form>` HTML plano + Ash directo
    (sin `AshPhoenix.Form`). `create_zone`/`create_group` con `args:` de padre fijo.

### Migración a CMS de iglesia (completado)

11. ✅ `Organization` como raíz. `Network belongs_to :organization`. `Member` + `GroupLeader`
    (y análogos) unificados en `Membership` (`profile_id`, `group_id`, `role` enum, `active`).
    `Group → Activity` rename intermedio. `Member.email` eliminado sin reemplazo (sin datos
    reales). Líderes ahora también generan fila de `Attendance` al crear `Meeting`
    (antes solo los `Member` planos). UX: agregar miembro a una actividad requiere `Profile`
    existente (trade-off conocido).

12. ✅ `Attendance` redesignado: `present? boolean` → `status atom`
    (`:unmarked | :present | :absent | :justified`) + `absence_reason` + `absence_reason_note`.
    `profile_id` directo (ya no `membership_id`).

13. ✅ `Title` + `ProfileTitle`: cargos eclesiásticos transversales independientes de
    `Membership.role`. Un `Profile` puede tener el mismo `Title` a múltiples scopes. Admin-only
    para create/update/destroy.

14. ✅ `MeetingAttendanceTitle`: adjunta todos los `ProfileTitle` que hacen match a una `Meeting`
    como fuente de asistencia, equivalente a `MeetingAttendanceGroup` para cargos sin roster
    de membresías. Política: autoriza vía grupo organizador de la meeting, no el scope del título.

15. ✅ `EventSchedule` → `Event` (unificado): recurrente o puntual, `tracks_attendance?`,
    `reporting_group_type_id` y/o `reporting_title_id + scope`. Validaciones `ExactlyOneScope`,
    `ValidateEventMode`, `HasReportingSource`. Trigger `AshOban` diario para recurring activos.
    create/update/destroy restringidos a `:coordinator` role.

16. ✅ Dashboard de asistencia movido de per-group a per-event (`EventDashboardLive`,
    `/events/:id/dashboard`). `AttendanceReport` → `EventAttendanceReport`.

17. ✅ Jerarquía rígida `Network > Zone > Activity` reemplazada por `Group` auto-referencial
    con `GroupType` admin-defined, `GroupTypeNesting` (qué tipos se anidan bajo cuáles) y
    `GroupTypeSettings` (embedded JSONB: `shows_nested_members?`, `allow_direct_members?`).
    `ActorManagesVia` reemplazado por `ActorManagesGroupRecursively` (recorre `parent_id`
    imperativo hasta 10 saltos). LiveViews y tests migrados de Activity a Group.
    `AdminGroupTypesLive` nuevo (`/admin/group-types/:organization_id`).

18. ✅ Identidad de `Meeting` extendida a `[:group_id, :week_date, :event_id]` para soportar
    un grupo con dos eventos tracked en la misma semana sin colisión. Characterization test
    confirmado primero.

19. ✅ `Event`/`Meeting` puede scoparse directamente a `Organization` (además de a `Group`).
    Validación `ExactlyOneScope` en ambos. `Meeting` org-scoped sin grupo propio — asistencia
    100% desde grupos adjuntados via `AttachDescendantGroupsByType`. Seeds actualizados con
    eventos org-scoped y asignaciones de `Title`.

20. ✅ `visitor_count` movido de `Meeting` a `MeetingAttendanceGroup` (un contador por grupo
    por reunión, en vez de uno global). `AttendanceLive` carga el MAG del grupo actual y suma
    todos los MAGs para la vista de organizador. `GroupTypeSettings` añadido con
    `shows_nested_members?` y `allow_direct_members?`.

---

## Fuera de alcance (pospuesto)

- Notas de reunión narrativas (ya existe campo `notes` básico).
- Registro nominal de visitas (solo `visitor_count` numérico).
- Multitenancy real de Ash (postergar hasta definir el modelo SaaS).
- Exposición vía JSON:API del dominio de grupos.
- Historial de cambios de grupo de un miembro, notas pastorales, reportes avanzados/gráficas.
- Alta rápida de `Profile` inline al agregar miembro (UX trade-off conocido desde paso 11).

---

## Decisiones cerradas

- "Semana calendario" = ISO 8601 (lunes a domingo). `week_date` guarda el lunes.
- `Group` auto-referencial con `GroupType` admin-defined en vez de tipos fijos en código.
  Permite que cada iglesia nombre su propia jerarquía sin cambios de código.
- Una sola tabla `Membership` (no `GroupLeader`/`ZoneLeader`/`NetworkLeader` separadas).
- `Attendance.profile_id` directo (no `membership_id`) para unificar la fuente desde grupos y títulos.
- `visitor_count` en `MeetingAttendanceGroup` (no en `Meeting`) para tracking por grupo.
- Events/Meetings org-scoped: la autorización cae al bypass `ActorIsAdmin` (no existe concepto
  de "líder de Organization" en `Membership`).
