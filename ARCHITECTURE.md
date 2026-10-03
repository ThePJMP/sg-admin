# ARCHITECTURE.md — Mapa de arquitectura de sg-admin

Aplicación Phoenix LiveView sobre Ash 3. Unas 29.700 líneas en `lib/`, dos
dominios Ash y 33 LiveViews. Una sola iglesia por despliegue.

> Las cifras salen de contar archivos, líneas y referencias con `grep` y `wc`
> (2026-10-03). No se ejecutó `mix xref`; los ciclos entre módulos están por
> confirmar con `mix xref graph`.

## Vista general

```
┌─────────────────────────── SgAdminWeb (capa web) ───────────────────────────┐
│  Router · LiveUserAuth · AuthOverrides · Layouts/Core/GroupSwitcher          │
│  ┌─ Operación ──┐ ┌─ Asistencia ─┐ ┌─ Consolidación ─┐ ┌─ Admin /admin/* ─┐  │
│  │ Home, Gente  │ │ Attendance,  │ │ Consolidacion,  │ │ 18 LiveViews     │  │
│  │ Profile      │ │ Captura, ... │ │ Caso, Captura   │ │ (Cinder tables)  │  │
│  └──────┬───────┘ └──────┬───────┘ └───────┬─────────┘ └────────┬─────────┘  │
└─────────┼────────────────┼─────────────────┼────────────────────┼────────────┘
          ▼                ▼                 ▼                    ▼
┌──────────────── SgAdmin.Groups (27 recursos, ~40 archivos) ───────────────────┐
│ Jerarquía │ Asistencia │ Eventos │ Cargos │ Seguimiento │ Lectura/Reportes │ … │
└──────────────────────────────┬──────────────▲────────────────────────────────┘
        depende de (24 archivos) ▼              │ depende de (12 archivos)
┌──────────────── SgAdmin.Accounts (4 recursos) ┴──────────────────────────────┐
│  User · Token · Profile · Household                                          │
└──────────────────────────────────────────────────────────────────────────────┘
 Transversal: AshPaperTrail, AshArchival, Oban/AshOban, Swoosh, RateLimiter, Postgres
```

## Módulos

### 1. Accounts (identidad y personas)
- **Ubicación:** [lib/sg_admin/accounts.ex](lib/sg_admin/accounts.ex), [accounts/](lib/sg_admin/accounts/) con `user`, `profile`, `household`, `token`, más `changes/`, `checks/` y `validations/`.
- **Responsabilidad:** credencial de acceso (magic link), ficha de persona (`Profile`), hogares, fusión de duplicados y notificaciones por email.
- **Acoplamiento:** bidireccional con Groups. Al menos 12 archivos de Accounts referencian `SgAdmin.Groups`, por ejemplo [profile.ex](lib/sg_admin/accounts/profile.ex), `merge_profile_into`, `create_public_signup_membership` y `no_open_follow_up_case`.
- **Simplificación:** `Profile` tiene 403 líneas y mezcla datos personales, estado de seguimiento y reglas de jerarquía.

### 2. Groups: jerarquía y tipos
- **Ubicación:** `group.ex`, `group_type*.ex`, `organization.ex`, `membership.ex`, `queries/` (`group_subtree`, `descendant_groups_by_type`, ...), `checks/actor_manages_group_recursively.ex`.
- **Responsabilidad:** árbol de grupos, tipos configurables, reglas de anidamiento, membresías (`member` o `guest`) y autorización recursiva por subárbol.
- **Acoplamiento:** es la base de casi todo. Asistencia, Eventos, Seguimiento y la web dependen de él.
- **Simplificación:** `actor_manages_group_recursively.ex` tiene 275 líneas y es el check de autorización central. Conviene tenerlo muy cubierto con tests.

### 3. Groups: asistencia, eventos y alertas
- **Ubicación:** `meeting`, `attendance`, `meeting_attendance_group`, `meeting_attendance_title`, `event`, `absence_reason`, `attendance_thresholds`, `attendance_alert_settings`, `changes/generate_*`.
- **Responsabilidad:** crear reuniones por evento, tomar asistencia, calcular visitantes y ausencias, y generar alertas de desconexión.
- **Acoplamiento:** lo consumen `AttendanceLive`, `AttendanceEntryLive`, `AttendanceAlertsLive`, `EventDashboardLive` y los reportes.
- **Simplificación:** ver candidatos de prioridad alta.

### 4. Groups: cargos
- **Ubicación:** `title`, `profile_title`.
- **Responsabilidad:** cargos (líderes, etc.) asignados a perfiles.
- **Acoplamiento:** bajo. Candidato a mover a Accounts o dejar como está.

### 5. FollowUp: seguimiento y consolidación (CRM)
- **Ubicación:** dominio `SgAdmin.FollowUp` ([follow_up.ex](lib/sg_admin/follow_up.ex), [follow_up/](lib/sg_admin/follow_up/)): `follow_up_track`, `follow_up_case`, `follow_up_seed`, `consolidation_stage`, `closure_*`, `case_*`, `track_team_member`, `activity*`, `eligible_owners`, `changes/log_case_*`.
- **Responsabilidad:** rutas de seguimiento, casos, etapas, criterios de cierre y actividades (notas y tareas con fecha).
- **Acoplamiento:** bidireccional con Accounts (`Profile` tiene reglas de caso abierto y de responsable). Lo usan `ConsolidationLive`, `CaseLive`, `CaptureLive`, `ProfileLive` y `AdminConsolidationStagesLive`.
- **Simplificación:** es un dominio completo dentro de `Groups`.

### 6. Groups: lectura, reportes y auditoría (módulos sin recurso Ash)
- **Ubicación:** `network_attendance_panel`, `network_people`, `event_attendance_report`, `member_attendance_report`, `person_attendance`, `attendance_alerts`, `system_health`, `audit_log`, `case_criteria`.
- **Responsabilidad:** consultas y agregaciones de solo lectura que alimentan paneles y pantallas de administración.
- **Acoplamiento:** dependen de casi todos los recursos de Groups y los consumen las LiveViews.
- **Simplificación:** `event_attendance_report` depende de la web (ver candidatos).

### 7. Web: operación del líder
- **Ubicación:** `home_live`, `members_live`, `profile_live`, `personas_live`, `group_dashboard_live`, `onboarding_live`, `signup_live`, [router.ex](lib/sg_admin_web/router.ex), [live_user_auth.ex](lib/sg_admin_web/live_user_auth.ex).
- **Responsabilidad:** pantallas del líder (Hoy, Asistencia, Gente), perfiles y registro público por token.
- **Acoplamiento:** consume los dos dominios. `HomeLive` y `MembersLive` mezclan lógica de consulta con la vista.

### 8. Web: panel de administración
- **Ubicación:** 18 LiveViews `admin_*` bajo `/admin`, más `admin_badges_hook` y `admin_people_helpers`.
- **Responsabilidad:** CRUD y configuración de grupos, tipos, cargos, eventos, personas, usuarios, auditoría, motivos, etapas y alertas. Usa Cinder para las listas.
- **Simplificación:** `AdminGroupLive` (1.010 líneas) y `AdminConsolidationStagesLive` (1.255 líneas) son los más grandes.

### 9. Web: componentes y helpers compartidos
- **Ubicación:** `components/` (`core_components`, `layouts`, `group_switcher`), `helpers/` (`event_scope`, `group_tracked_events`, `supervised_events`, `es_date`), `contact_links`, `cinder_theme`.
- **Responsabilidad:** UI reutilizable y utilidades de alcance de eventos.
- **Acoplamiento:** `helpers/` es de la web, pero Groups lo importa (ver candidatos).

### 10. Infraestructura
- **Ubicación:** `application.ex`, `repo.ex`, `mailer.ex`, `rate_limiter.ex`, `secrets.ex`, `local_date.ex`, `lib/mix/tasks/sg_admin.seed_org.ex`, `organization_seed`, `follow_up_seed`.
- **Responsabilidad:** arranque, base de datos, correo, límite de tasa por IP, secretos y seeds.
- **Nota:** el mailer sigue en modo Local, lo que bloquea el piloto.

## Candidatos a simplificación

### 🔴 Prioridad alta

| Candidato | Hallazgo | Propuesta |
|---|---|---|
| `AttendanceLive` ([attendance_live.ex](lib/sg_admin_web/live/attendance_live.ex)) | 1.889 líneas, 108 funciones, 20 `handle_event` y 6 módulos de dominio referenciados. Es el mayor monolito interno. | Dividir en LiveComponents (captura, lista de grupos, visitantes, motivos) y mover las reglas a un módulo de contexto. |
| Dependencia inversa Groups → Web | `Groups.EventAttendanceReport` hace `alias SgAdminWeb.Helpers.EventScope`, y hay una referencia a `SgAdminWeb.RoleLabels` en `group_type_settings.ex`. El dominio no debería conocer la web. | Mover `EventScope` a `SgAdmin.Groups` (por ejemplo `Groups.Queries`). |
| Ciclo Groups ↔ Accounts | 24 archivos de Groups usan Accounts y 12 de Accounts usan Groups, así que no hay una frontera real. | Decidir una dirección. Accounts no debería conocer seguimiento ni membresías: mover `no_open_follow_up_case`, `follow_up_owner_in_scope` y `create_public_signup_membership` hacia Groups. |

### 🟡 Prioridad media

| Candidato | Hallazgo | Propuesta |
|---|---|---|
| Dominio `Groups` demasiado ancho | 27 recursos en un solo dominio, con seguimiento (CRM) como sub-dominio autónomo. | Extraer `SgAdmin.FollowUp` (casos, rutas, actividades, etapas, cierres) y quizá `SgAdmin.Attendance`. |
| LiveViews con consultas Ash directas | `Ash.Query`, `Ash.read` o `Ash.get` en 26 LiveViews. Los mayores: `AdminGroupLive` (27), `MembersLive` (16), `AdminPeopleLive` (16), `AdminMergeLive` (13), `AdminGroupTypeLive` (13). | Pasar a funciones de code interface en el dominio, como ya hace `AttendanceEntryLive`. |
| LiveViews admin de más de 1.000 líneas | `AdminConsolidationStagesLive` (1.255 líneas, 24 eventos) y `AdminGroupLive` (1.010 líneas). | Extraer componentes y formularios. |
| `HomeLive` y `MembersLive` | 971 y 957 líneas. | Partir por secciones. |

### 🟢 Está sano
- `Checks`, `Changes` y `Validations` están separados por tipo y con nombres descriptivos.
- Los reportes están en módulos de solo lectura.
- Hay un solo punto de entrada a datos por dominio (`Groups`, `Accounts`) y los tests cubren autorización, jerarquía y rate limiter.

## Frontera Accounts ↔ Groups / FollowUp

Groups y FollowUp dependen de Accounts (`Profile` y `User` son sujeto y actor
de todo). Accounts conoce a los otros dominios **solo** por:

1. **Relaciones de `Profile`** hacia `Membership`, `Attendance`, `FollowUpCase` y
   `ConsolidationStage`, y `Household.organization`. Son inherentes al modelo
   relacional.
2. **Checks de alcance** que dependen de la jerarquía (`ActorManagesProfileGroups`,
   `ActorManagesMembershipGroup` en las policies de `Profile` y `Household`):
   quién ve o edita un `Profile` depende de los grupos que lidera.
3. **Un único disparador**: `Profile.send_task_digest` (el trigger de AshOban itera
   perfiles) delega en `FollowUp.TaskDigest.deliver/1`, que es quien consulta y
   envía.

Todo lo demás que antes vivía en Accounts y orquestaba otros dominios se movió
a quien lo posee:

| Antes (Accounts) | Ahora |
|---|---|
| `Changes.MergeProfileInto` | `SgAdmin.ProfileMerge.run/3` (valida y archiva con `Accounts.merge_profile_into`, mueve el historial en la misma transacción) |
| `Validations.NoOpenFollowUpCase`, `FollowUpOwnerInScope`, `Changes.LogFollowUpOwnerChange` | `SgAdmin.FollowUp.assign_profile_owner/3` (`FollowUp.OwnerAssignment`) |
| `Changes.NormalizePhone` buscaba la organización | recibe el argumento `default_country_code` (`Groups.default_country_code/1`) |
| `Changes.SetHouseholdOrganization` | `Household.create` acepta `organization_id`; lo pasa el LiveView |
| Registro público | `Groups.PublicSignup.register/1` |

**Regla:** no añadir a Accounts lógica de seguimiento, asistencia ni membresías.
`Accounts.merge_profile_into/3` y `Accounts.assign_follow_up_owner/3` son solo la
parte autorizada y de escritura: llamarlas siempre a través de `ProfileMerge.run/3`
y `FollowUp.assign_profile_owner/3`.

## Orden recomendado
1. Quitar la dependencia Groups → Web (cambio pequeño y de bajo riesgo).
2. Resolver el ciclo Accounts ↔ Groups.
3. Partir `AttendanceLive` en componentes.
4. Evaluar la extracción de `FollowUp`, solo si la etapa 10d va a crecer mucho.

## Control de progreso

- [x] 1. Quitar la dependencia inversa Groups -> Web (`EventScope` y `RoleLabels`).
- [x] 2. Resolver el ciclo bidireccional Accounts <-> Groups. Acotado a relaciones, checks de jerarquía y un disparador; la orquestación se movió a `ProfileMerge`, `FollowUp.OwnerAssignment`, `Groups.PublicSignup` (ver «Frontera Accounts ↔ Groups / FollowUp»).
- [x] 3. Refactorizar `AttendanceLive` (el monolito de 1.889 líneas) en LiveComponents. Resultado: 850 líneas; lógica en `Groups.AttendanceNetwork` y `Groups.WeekMeeting`, piezas de vista en `AttendanceComponents` (funcionales) y `AttachedGroupsModal` (LiveComponent, el único con estado propio).
- [x] 4. Extraer el subdominio `SgAdmin.FollowUp`: 10 recursos, 71 funciones de code interface y 46 módulos movidos a `lib/sg_admin/follow_up/`. Sin migraciones. Groups solo referencia FollowUp desde `PublicSignup`, `Changes.GenerateNextRecurrence`, `GroupTypeSettings` y `OrganizationSeed`.
- [x] 5. Migrar las consultas Ash directas en LiveViews a funciones de Code Interface en el dominio. Quedan solo las que exige Cinder (`Ash.Query.for_read` y filtros de columna) y 5 `Ash.load!` sobre registros ya cargados.
- [x] 6. Dividir las LiveViews administrativas de más de 1.000 líneas. `AdminConsolidationStagesLive` 1.255 -> 393 (un módulo por panel en `components/consolidation_admin/`, con attrs declarados); `AdminGroupLive` 1.005 -> 456 (`AdminGroupComponents`); `MembersLive` 960 -> 396 (`MembersComponents`); flujo «Añadir personas» compartido en `Helpers.GroupRoster`.

## Convenciones

- **Idioma del código:** módulos, archivos, funciones, atributos, assigns, eventos, ids del DOM, rutas y parámetros de query van en inglés (`/people`, `?filter=all`, `leadership_section`). Solo el texto visible al usuario está en español.
- **LiveViews grandes:** la vista se parte en componentes funcionales con `attr` declarados (`HomeComponents`, `HomeMetricsComponents`, `ProfileComponents`, `MembersComponents`, `AdminGroupComponents`, `GroupRosterComponents`, `AttendanceComponents`, `AlertsComponents`, `EventDashboardComponents`, `ConsolidationAdmin.*`); los eventos siguen en el LiveView. Solo `AttachedGroupsModal` es un LiveComponent, porque tiene estado propio.
- **Consultas:** las LiveViews usan el code interface de los dominios (`Groups`, `Accounts`, `FollowUp`). Lo que queda de `Ash.Query` en la web es lo que exige Cinder.

## Estado de las LiveViews grandes

Ninguna supera las 700 líneas (`AttendanceLive` 670, `ConsolidationLive` 588,
`CaseLive` 569, `AdminGroupTypeLive` 561). Lo que queda en ellas es
orquestación de eventos y carga de datos, no plantilla.

## Pendiente conocido

- `AdminGroupComponents` y `MembersComponents` conservan por separado la sección de personas y la tarjeta de registro: no son duplicados, cada pantalla muestra cosas distintas (estados de fila y aprobación, selector miembro/invitado, textos de admin). Lo común vive en `GroupRosterComponents`.
