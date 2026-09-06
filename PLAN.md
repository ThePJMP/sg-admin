# PLAN.md — Gestión de Grupos Pequeños

Herramienta para que una iglesia gestione su jerarquía de grupos, **tome
asistencia semanal**, y sus líderes vean quién se está desconectando. Una
sola iglesia por despliegue (multitenancy real pospuesto). Interfaz Phoenix
LiveView; la API JSON:API queda disponible pero fuera de alcance.

Este documento describe el **estado actual**. El handoff de diseño del panel
de administración vive en `design_handoff_admin/` (README + mockups).

---

## Modelo de dominio

### `SgAdmin.Accounts`

**`User`** — credencial de acceso (magic link, `AshAuthentication`).
- `email` (ci_string, único)
- `admin` (boolean) — **autoridad de administración del sistema**. Vive en la
  credencial, no en la persona: un administrador técnico puede operar sin
  `Profile`. La comprueba `Checks.ActorIsAdmin` (bypass en cada recurso).
- `suspended?` (boolean) — se activa al archivar el `Profile` vinculado
  (`Changes.SetLinkedUserSuspended`); revoca todos los tokens.
- `last_signed_in_at` — sellado por el sign-in; alimenta "Último acceso".
- `has_one :profile`
- Paper trail: `invite`, `set_suspended`, `set_admin` (el sign-in se ignora).

**`Profile`** — la ficha de una persona, sujeto de la asistencia. `1:1`
nullable con `User` en ambos sentidos.
- `first_name` / `paternal_last_name` / `maternal_last_name` → `name`
  compuesto (`Changes.ComposeFullName`)
- `phone`, `date_of_birth`, `occupation`, `address`
- `admin` — **calculación de solo lectura** que refleja `user.admin`
- `belongs_to :user` (nullable)
- `AshArchival` + paper trail. Archivar suspende al usuario vinculado.
- Acciones destacadas: `create`, `create_roster_member` (sin `User`),
  `link_user` (admin), `merge_into` (fusión de duplicados, admin, §6).

**`ProfileNote`** — nota pastoral libre sobre un `Profile`, con `author_profile`.

**`PersonPreviewSettings`** — fila única; qué campos muestra el panel de
vista rápida de persona (`PersonPreviewComponents`).

### `SgAdmin.Groups`

**`Organization`** — raíz de la jerarquía; hoy una sola fila.
- `name`
- `attendance_alert_settings` (embebido `AttendanceAlertSettings`, JSONB):
  `consecutive_absences_threshold` (2–4), `window_weeks` (3–26),
  `notify_network_leader_on_silence?`, `watch_newcomers?`
- `:create` siembra los cinco `AbsenceReason` estándar
  (`Changes.SeedAbsenceReasons`)
- Paper trail (chiefly `update_attendance_alert_settings`).

**`GroupType`** — plantilla de comportamiento por `Organization`, admin-defined.
- `name`, `allow_root?`
- `settings` (embebido `GroupTypeSettings`, JSONB): `shows_nested_members?`,
  `allow_direct_members?`, `member_creation_mode`
  (`:direct` / `:requires_approval` / `:disabled`), `allow_leader_subgroups?`,
  `show_in_person_preview?`, `exclusive_membership?`, y etiquetas de rol
  (`member_label`, …)
- `GroupTypeNesting` (`parent_type_id`, `child_type_id`) expresa qué tipos se
  anidan bajo cuáles.
- `AshArchival` + paper trail. Identidad `[:organization_id, :name]`.

**`Group`** — nodo auto-referencial de la jerarquía (reemplaza
`Network`/`Zone`/`Activity`).
- `name`, `belongs_to :parent, Group` (nullable = raíz)
- `belongs_to :group_type` (nullable), `belongs_to :organization`
- Anidamiento de profundidad arbitraria; `Validations.GroupTypeAllowedUnderParent`
- Archivar archiva todo el subárbol (`archive_related [:children]`).
- Agregados: `active_members_count`, `leaders_count`.
- `AshArchival` + paper trail.

**`Membership`** — relación `Profile` ↔ `Group` con `role`
(`:member | :sub_leader | :leader | :coordinator`) y `active`.
- `approval_status` (`:pending | :approved | :rejected`) — según
  `GroupTypeSettings.member_creation_mode`
- Identidad `[:profile_id, :group_id]`; el rol se cambia con `:update`
- Los roles de liderazgo autorizan gestión sobre el grupo **y sus ancestros**
- Paper trail. `reassign_to` (usada por `Profile.merge_into`).

**`Event`** — declara un evento para un `Group` XOR una `Organization`.
- Recurrente (`is_recurring?`, `weekday`) o puntual (`date`/`time`)
- `tracks_attendance?`, `allow_visitors?`, `defines_presence?` (el evento
  cuyo promedio es la cifra de compromiso de su tipo, `SinglePresenceEvent`)
- Fuente(s) de asistencia: `reporting_group_type_id` y/o
  `reporting_title_id` + `reporting_title_scope_group_id`
  (`Validations.HasReportingSource`)
- Trigger diario `AshOban` para recurrentes activos: get-or-create la
  `Meeting` de la semana
- Org-scoped: agrega asistencia de todos los grupos descendientes
- `AshArchival` + paper trail. Restringido a `:coordinator`.

**`Meeting`** — reunión semanal. `week_date` (lunes ISO), `event_id`
(nullable), `notes`. Identidad `[:group_id, :week_date, :event_id]`
(`nils_distinct?: false`) o la variante org-scoped.

**`MeetingAttendanceGroup`** — join `Meeting` ↔ `Group` como fuente de
asistencia. `visitor_count` por grupo. Al crearse genera una `Attendance`
por membresía activa aprobada.

**`MeetingAttendanceTitle`** — join `Meeting` ↔ `Title` @ scope; incluye un
cargo transversal sin crear un grupo para ello.

**`Attendance`** — presencia de un `Profile` en una `Meeting`.
- `status` (`:unmarked | :present | :absent | :justified`)
- `belongs_to :reason, AbsenceReason` (columna `absence_reason_id`),
  `absence_reason_note`
- `marked_by` / `marked_at` (sellado por `Changes.StampAttendanceMarker`)
- `source_meeting_attendance_group_id` XOR `source_meeting_attendance_title_id`
- Identidad `[:meeting_id, :profile_id]`. Las filas se crean solas al
  adjuntar un roster; la pantalla solo las actualiza.

**`AbsenceReason`** — el motivo que elige el líder al marcar una falta
(reemplaza el enum). Por `Organization`.
- `name`, `breaks_streak?` (default true)
- **`breaks_streak?` lo lee `AttendanceAlerts` por fila, no por `status`**:
  una falta `:justified` con motivo `breaks_streak?: false` sigue sumando a
  la racha.
- Agregado `uses_this_month`. `AshArchival` + paper trail.

**`AttendanceContact`** — registro de que un líder contactó a alguien tras
una alerta. Una vez registrado, la fila de alerta cuenta como atendida
dentro de la ventana.

**`Title`** / **`ProfileTitle`** — cargos eclesiásticos transversales
("Anciano"), independientes de `Membership.role`. `ProfileTitle.scope_group_id`
nullable (nil = nivel org). `AshArchival` + paper trail.

### Agregación (módulos planos, no recursos)

- **`SystemHealth`** — portada de `/admin`: cuatro conteos base y "Cosas que
  arreglar" (grupo sin líder, tipo sin evento, duplicados, usuario sin
  ficha, persona sin grupo), ordenado por lo que invalida una medición.
- **`AttendanceAlerts`** — el motor de la pantalla Alertas. Por persona y
  por evento aplicable: `base?`, `streak` (según `reason.breaks_streak?`),
  `fallen?`. Clasifica en `:disconnecting` / `:dropped_event`; listas
  aparte `:no_data`, `:followups`, `:newcomers`, `:silent_groups`.
- **`EventAttendanceReport`** / **`NetworkAttendancePanel`** — los % por
  evento / red. `AttendanceThresholds` es la fuente única de los umbrales
  de color (80 / 65).
- **`AuditLog`** — lectura combinada de las tablas `*_versions` para
  `/admin/auditoria`.
- **`NetworkPeople`** — el directorio de la pantalla Personas del líder.

---

## Autorización

- **`Checks.ActorIsAdmin`** (bypass en cada recurso): `user.admin == true` →
  acceso total.
- **`Checks.ActorManagesGroupRecursively`**: recorre `parent_id` (máx. 10
  saltos); verdadero si el actor tiene `Membership` de liderazgo en el grupo
  o un ancestro. Opción `:roles` (p. ej. `[:coordinator]` para `Event`).
  Para joins de asistencia resuelve el grupo organizador de la `Meeting`.
- **`LiveUserAuth`**: `:live_user_required` → `:ensure_not_suspended` →
  `:ensure_profile` (redirige a `/onboarding`) → `:ensure_admin`
  (`user.admin`, solo rutas `/admin`).

---

## Rutas LiveView

### Líder / miembro

| Ruta | LiveView |
|---|---|
| `/` | `HomeLive` — panel de red / selector |
| `/asistencia` | `AsistenciaLive` |
| `/alertas` | `AttendanceAlertsLive` (regla en solo-lectura; carriles de silencio y recién llegados) |
| `/personas` | `PersonasLive` — directorio con pulso de 6 semanas |
| `/profiles/:id` | `ProfileLive` |
| `/events/:id/attendance` · `/groups/:id/attendance` | `AttendanceLive` |
| `/groups/:id/members` | `MembersLive` |
| `/events/:id/dashboard` · `/groups/:id/dashboard` | dashboards |
| `/onboarding` | `OnboardingLive` |

### Panel de administración (`design_handoff_admin/`)

| Ruta | LiveView |
|---|---|
| `/admin` | `AdminLive` — Salud del sistema |
| `/admin/eventos` · `/admin/eventos/:id` | tabla + detalle de evento |
| `/admin/tipos` · `/admin/tipos/nueva` · `/admin/tipos/:id` | tabla + alta + detalle de tipo |
| `/admin/grupos` · `/admin/grupos/:id` | tabla + detalle de grupo (con "Personas del grupo") |
| `/admin/personas` | `AdminPeopleLive` — tabla de fichas |
| `/admin/personas/fusionar/:a/:b` | `AdminMergeLive` — fusión de duplicados |
| `/admin/users` | `AdminUsersLive` — tabla de credenciales, invitar usuario |
| `/admin/alertas` | `AdminAlertsConfigLive` — la regla base |
| `/admin/motivos` | `AdminAbsenceReasonsLive` |
| `/admin/auditoria` | `AdminAuditLive` |
| `/admin/catalog` · `/admin/titles/*` · `/admin/person-preview-settings` | catálogo y cargos |

Las cinco tablas de `/admin` usan `Cinder.collection` (paginación, orden,
búsqueda y filtros sincronizados en la URL); el eje Activos/Todos lo lleva
un segmento propio (`admin_segment/1`) y el param `?filtro=`.

---

## Estado del panel de administración

Plan de 12 etapas (`design_handoff_admin/README.md` §§). Estado:

| Etapa | Estado |
|---|---|
| 1 · Shell (`Layouts.admin`, 4 grupos de nav) | ✅ |
| 2 · Archivado transversal (`AshArchival`) + suspensión de acceso | ✅ |
| 3 · Salud del sistema (`SystemHealth`) | ✅ |
| 4 · Armazón de tablas (Eventos / Tipos / Grupos) + detalles | ✅ |
| 5 · Detalle de evento (aside "Alcance resultante") | ✅ |
| 6 · Personas · Usuarios · el vínculo (columna Acceso, "Sin ficha", invitar) | ✅ |
| 7 · Configuración de alertas (umbral + 2 conmutadores, aside en vivo) | ✅ |
| 8 · Motivos de ausencia como recurso (+ migración de datos + captura) | ✅ |
| 9 · Registro de auditoría (`AshPaperTrail` en 8 recursos) | ✅ |
| 10 · Diálogos destructivos (`admin_dialog`, teclear el nombre / `FUSIONAR`) | ✅ |
| 11 · Fusión de duplicados (`Profile.merge_into`) | ✅ |
| 12 · Formularios de alta (Tipos/Grupos/Personas/Usuarios/Motivos) | ✅ |

**Etapa 12**: sin mockup, se resolvió por precedente. Tipos y Grupos van a
página propia (`/admin/tipos/nueva`, `/admin/grupos/nueva`) que redirige al
detalle para el resto. Usuarios usa el modal de invitar (§4). Personas usa
un modal que **busca primero** — "Crear ficha de «X»" solo aparece sin
resultados — para no hacer de teclear un nombre el camino de menor
resistencia. Motivos tiene un alta inline en su propia tabla.

Fuera del plan de etapas, esta tanda de trabajo también:

- Movió `admin` de `Profile` a `User` (autoridad en la credencial, §4).
- Retiró `AttendanceAlertSettings.justified_breaks_streak?` (redundante con
  `AbsenceReason.breaks_streak?`).
- Migró las cinco tablas de `/admin` a `Cinder.collection`.

### Límites conocidos

- Un administrador sin `Profile` puede operar el dominio pero no el shell de
  `/admin` (necesita nombre para la barra lateral). `:ensure_profile` lo
  manda a onboarding.
- `AttendanceAlerts.silent_groups` solo considera meetings scoped a grupo;
  el silencio de un evento org-scoped no se atribuye a un grupo.
- El "toast oscuro" de la Etapa 10 usa el sistema de flash existente; las
  filas de tabla siguen usando `data-confirm` nativo para archivar (solo las
  zonas destructivas de las páginas de detalle tienen el diálogo con estilo).
- `list_organizations!() |> hd` en varias pantallas asume una sola
  organización.

---

## Flags de configuración

| `config :sg_admin, ...` | Efecto |
|---|---|
| `admin_audit_log: false` | Retira `/admin/auditoria` de la nav y la ruta (`mostrarAuditoria`) |
| `admin_permanent_delete: false` | Oculta "Borrar definitivamente" en las páginas de detalle (`permitirBorrado`) |

---

## Estrategia de testing

- Characterization tests sobre `User`/`Accounts` antes de extenderlos.
- Policies de jerarquía: tests por rol confirmando acceso y ausencia de
  fugas entre ramas hermanas.
- Reglas de negocio: identidades únicas, generación automática de
  `Attendance`, migraciones de datos.
- LiveView: tests para los flujos críticos (tomar asistencia, invitar,
  fusionar, config de alertas, diálogos destructivos).
- Disciplina: `mix test` + `mix compile --warnings-as-errors` en verde antes
  de avanzar; formatear solo los archivos tocados.

---

## Decisiones cerradas

- "Semana calendario" = ISO 8601 (lunes a domingo); `week_date` guarda el lunes.
- `Group` auto-referencial con `GroupType` admin-defined, no tipos fijos en
  código. Cada iglesia nombra su jerarquía sin cambios de código.
- Una sola tabla `Membership` (no `GroupLeader`/`ZoneLeader`/`NetworkLeader`).
- `Attendance.profile_id` directo (no `membership_id`) para unificar la
  fuente desde grupos y títulos.
- `visitor_count` en `MeetingAttendanceGroup` (por grupo, no global).
- Autoridad de administración en `User.admin`, no en `Profile`.
- La racha de ausencias la corta (o no) `AbsenceReason.breaks_streak?` por
  fila, no `Attendance.status`.
- El panel usa el lenguaje visual de `Layouts.dashboard` (DaisyUI), no el
  Modernist estricto de 2px del mockup; se conserva estructura e IA.
- Archivar por defecto; borrar definitivamente solo desde la zona
  destructiva de una página de detalle y tecleando el nombre exacto.

---

## Fuera de alcance

- Multitenancy real de Ash (pospuesto hasta definir el modelo SaaS).
- Exposición del dominio de grupos vía JSON:API.
- Notificaciones reales (email/push) — hoy los avisos son listas en pantalla.
- Importación masiva, branding, facturación, cursos, finanzas.
- CRM de personas / embudo de consolidación: `design_handoff_asistencia/ETAPA_9.md`.
