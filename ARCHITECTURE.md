# ARCHITECTURE.md — Mapa de arquitectura de sg-admin

Aplicación Phoenix LiveView sobre Ash 3. Unas 30.500 líneas en `lib/`, tres
dominios Ash (`Accounts`, `Groups`, `FollowUp`) y 33 LiveViews. Una sola
iglesia por despliegue.

> Cifras medidas el 2026-10-05 con `mix xref graph`, `grep` y `wc`. Los recursos
> salen de los bloques `resource` de cada módulo de dominio.

## Vista general

```
┌──────────────────────────── SgAdminWeb (capa web) ───────────────────────────┐
│  Router · LiveUserAuth · AuthOverrides · Layouts/Core/GroupSwitcher           │
│  ┌─ Operación ──┐ ┌─ Asistencia ─┐ ┌─ Consolidación ─┐ ┌─ Admin /admin/* ─┐   │
│  │ Home, Gente  │ │ Attendance,  │ │ Consolidation,  │ │ 19 LiveViews     │   │
│  │ Profile      │ │ Captura, ... │ │ Case, Capture   │ │ (Cinder tables)  │   │
│  └──────┬───────┘ └──────┬───────┘ └───────┬─────────┘ └────────┬─────────┘   │
└─────────┼────────────────┼─────────────────┼────────────────────┼─────────────┘
          ▼                ▼                 ▼                    ▼
┌─ SgAdmin.Groups (13 recursos) ─┐  ◄──►  ┌─ SgAdmin.FollowUp (10 recursos) ─┐
│ Jerarquía · Membresías · Cargos │        │ Rutas · Casos · Etapas · Cierres  │
│ Reuniones · Asistencia · Eventos│        │ Actividades · Digest de tareas    │
│ Reportes y paneles de lectura   │        └──────────────┬────────────────────┘
└───────────────┬─────────────────┘                       │
                ▼                                         ▼
┌──────────────── SgAdmin.Accounts (4 recursos) ────────────────────────────────┐
│  User · Token · Profile · Household                                           │
└───────────────────────────────────────────────────────────────────────────────┘
 Transversal: AshPaperTrail, AshArchival, Oban/AshOban, Swoosh (Resend), RateLimiter, Postgres
```

## Dependencias entre dominios

Archivos que mencionan al otro dominio (2026-10-05):

| Desde → hacia | Archivos |
|---|---|
| Groups → Accounts | 24 |
| FollowUp → Accounts | 25 |
| FollowUp → Groups | 12 |
| Groups → FollowUp | 4 (`PublicSignup`, `Changes.GenerateNextRecurrence`, `GroupTypeSettings`, `OrganizationSeed`) |
| Accounts → Groups | 3 |
| Accounts → FollowUp | 2 |
| Dominios → Web | 6, pero solo `Application` (arranque) y los dos emails (`verified_routes`) son dependencias reales; el resto son comentarios |

`mix xref graph --format cycles` solo muestra ciclos de compilación entre un
dominio y sus propios recursos (el patrón normal de Ash) y uno grande de
compilación conectada. No hay un ciclo directo Accounts ↔ Groups.

## Módulos

### 1. Accounts (identidad y personas)
- **Ubicación:** [lib/sg_admin/accounts.ex](lib/sg_admin/accounts.ex) y [accounts/](lib/sg_admin/accounts/): `user`, `profile`, `household`, `token`, más `changes/`, `checks/`, `validations/`.
- **Responsabilidad:** credencial de acceso (magic link), ficha de persona (`Profile`), hogares y la parte autorizada de la fusión de duplicados.
- **Frontera:** ver «Frontera Accounts ↔ Groups / FollowUp». `Profile` (394 líneas) es el recurso más grande y sigue mezclando datos personales con reglas de alcance.

### 2. Groups: jerarquía, membresías y cargos
- **Recursos:** `Organization`, `Group`, `GroupType`, `GroupTypeNesting`, `Membership`, `Title`, `ProfileTitle`.
- **Otros módulos:** `queries/` (`group_subtree`, `descendant_groups_by_type`, `subtree_member_count`, ...), `checks/actor_manages_group_recursively.ex`, `public_signup.ex`, `organization_seed.ex`.
- **Responsabilidad:** árbol de grupos, tipos configurables, reglas de anidamiento, membresías (`member` o `guest`), cargos y autorización recursiva por subárbol.
- **Riesgo:** `actor_manages_group_recursively.ex` (275 líneas) es el check de autorización central; debe estar muy cubierto por tests.

### 3. Groups: reuniones, asistencia y eventos
- **Recursos:** `Event`, `Meeting`, `Attendance`, `MeetingAttendanceGroup`, `MeetingAttendanceTitle`, `AbsenceReason`.
- **Otros módulos:** `attendance_network`, `week_meeting`, `attendance_roster`, `attendance_thresholds`, `attendance_alert_settings`, `event_scope`, `changes/generate_*`.
- **Responsabilidad:** crear reuniones por evento, tomar asistencia, contar visitantes y ausencias.
- **Candidato a dominio propio** (`SgAdmin.Attendance`), junto con el módulo 4.

### 4. Groups: lectura, reportes y auditoría (sin recurso Ash)
- **Módulos:** `network_attendance_panel`, `network_people`, `event_attendance_report`, `member_attendance_report`, `person_attendance`, `attendance_alerts` (451 líneas), `system_health`, `audit_log`.
- **Responsabilidad:** consultas y agregaciones de solo lectura que alimentan paneles y pantallas de administración.
- **Nota:** mezcla reportes de asistencia (cohesivos) con `audit_log` y `system_health` (transversales).

### 5. FollowUp: seguimiento y consolidación (CRM)
- **Ubicación:** [lib/sg_admin/follow_up.ex](lib/sg_admin/follow_up.ex) y [follow_up/](lib/sg_admin/follow_up/).
- **Recursos:** `FollowUpTrack`, `FollowUpCase`, `ConsolidationStage`, `ClosureCriterion`, `ClosureReason`, `CaseCheck`, `CaseSource`, `TrackTeamMember`, `Activity`, `ActivityParticipant`.
- **Otros módulos:** `OwnerAssignment`, `TaskDigest`, `TaskDigestEmail`, `EligibleOwners`, `FollowUpSeed`.
- **Responsabilidad:** rutas de seguimiento, casos, etapas, criterios de cierre y actividades (notas y tareas con fecha).

### 6. Web: operación del líder
- **Ubicación:** `home_live`, `members_live`, `profile_live`, `personas_live`, `group_dashboard_live`, `onboarding_live`, `signup_live`, `attendance_*`, `capture_live`, `consolidation_live`, `case_live`, [router.ex](lib/sg_admin_web/router.ex), [live_user_auth.ex](lib/sg_admin_web/live_user_auth.ex).
- **Responsabilidad:** pantallas del líder (Hoy, Asistencia, Gente), perfiles, seguimiento y registro público por token.

### 7. Web: panel de administración
- **Ubicación:** 19 LiveViews `admin_*` bajo `/admin`, más `admin_badges_hook` y `admin_people_helpers`.
- **Responsabilidad:** CRUD y configuración de grupos, tipos, cargos, eventos, personas, usuarios, auditoría, motivos, etapas y alertas. Usa Cinder para las listas.

### 8. Web: componentes y helpers compartidos
- **Ubicación:** `components/` (`core_components`, `layouts`, `group_switcher`, `*_components`), `helpers/` (`group_roster`, `group_tracked_events`, `supervised_events`, `es_date`), `contact_links`, `cinder_theme`.
- **Eventos de un grupo:** la resolución vive en `Groups.TrackedEvents` (`resolve/2` con efecto de generar la reunión, `applicable/2` y `trackable?/2` de solo lectura). `Helpers.GroupTrackedEvents` solo arma la ruta de asistencia.

### 9. Infraestructura
- **Ubicación:** `application.ex`, `repo.ex`, `mailer.ex`, `rate_limiter.ex`, `secrets.ex`, `local_date.ex`, `lib/mix/tasks/sg_admin.seed_org.ex`.
- **Correo:** en producción `SgAdmin.Mailer` usa Resend. `Mailer.new_email/0` arma el correo con el remitente configurado (`:mail_from`). Variables obligatorias: `RESEND_API_KEY`, `MAIL_FROM_ADDRESS`, `PHX_HOST` (opcional: `MAIL_FROM_NAME`). El dominio del remitente debe estar verificado en Resend.
- **Despliegue:** `Dockerfile` (generado con `mix phx.gen.release --docker`) construye un release; al arrancar corre `SgAdmin.Release.migrate` y luego el servidor en `PORT` (4000 por defecto). Variables obligatorias: `DATABASE_URL`, `SECRET_KEY_BASE`, `TOKEN_SIGNING_SECRET`, `PHX_HOST` y las de correo de arriba. Detrás de Traefik (Easypanel) la IP del alta pública sale de la última entrada de `x-forwarded-for` (`SignupLive`). El usuario de la base debe poder crear extensiones (las migraciones las instalan).
- **Emails existentes:** magic link (`Accounts.User.Senders.SendMagicLinkEmail`) y digest de tareas (`FollowUp.TaskDigestEmail`), ambos en español.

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

## Convenciones

- **Idioma del código:** módulos, archivos, funciones, atributos, assigns, eventos, ids del DOM, rutas y parámetros de query van en inglés (`/people`, `?filter=all`, `leadership_section`). Solo el texto visible al usuario está en español.
- **LiveViews grandes:** la vista se parte en componentes funcionales con `attr` declarados (`HomeComponents`, `HomeMetricsComponents`, `ProfileComponents`, `MembersComponents`, `AdminGroupComponents`, `GroupRosterComponents`, `AttendanceComponents`, `AlertsComponents`, `EventDashboardComponents`, `ConsolidationAdmin.*`); los eventos siguen en el LiveView. Solo `AttachedGroupsModal` es un LiveComponent, porque tiene estado propio.
- **Consultas:** las LiveViews usan el code interface de los dominios (`Groups`, `Accounts`, `FollowUp`). Lo que queda de `Ash.Query` en la web (6 LiveViews) es lo que exige Cinder.
- **Dominio sin web:** `SgAdmin.*` no debe depender de `SgAdminWeb.*`, salvo `Application` y el `verified_routes` de los dos emails. Lo vigila `test/sg_admin/architecture_test.exs`.
- **Correo:** todo email parte de `Mailer.new_email/0`; nunca un remitente fijo.

## Estado

Ninguna LiveView supera las 700 líneas (`AttendanceLive` 670, `ConsolidationLive` 588,
`CaseLive` 569, `AdminGroupTypeLive` 561). Los recursos y módulos más grandes del
dominio son `attendance_alerts` (451), `event_attendance_report` (415), `Profile` (394)
y `attendance_network` (383).

## Historial de refactor (completado)

1. Groups → Web: se quitaron `EventScope` y `RoleLabels` del dominio.
2. Ciclo Accounts ↔ Groups acotado a relaciones, checks de jerarquía y un disparador.
3. `AttendanceLive` 1.889 → 670 líneas (`Groups.AttendanceNetwork`, `Groups.WeekMeeting`, `AttendanceComponents`, `AttachedGroupsModal`).
4. Extracción de `SgAdmin.FollowUp` (10 recursos, sin migraciones).
5. Consultas Ash directas de las LiveViews pasadas a code interface.
6. LiveViews admin de más de 1.000 líneas divididas en componentes.
7. Mailer real (Resend) y remitente configurable (2026-10-05).
8. Alcance de eventos unificado en `Groups.TrackedEvents` (antes había tres copias del mismo lookup) y test que vigila Dominio → Web (2026-10-05).

## Pendiente

- [ ] Evaluar `SgAdmin.Attendance` como dominio propio (módulos 3 y 4), solo si el piloto confirma que va a crecer.
- [x] Cobertura de tests documentada: el check recursivo en `test/sg_admin/groups/checks/actor_manages_group_recursively_test.exs` (relación self/ancestor/none, nil-safety, roles acotados, tope de 10 saltos, `managed_group_ids/2`) y la aprobación de membresías en `test/sg_admin/groups/membership_approval_test.exs` (modos `:direct`, `:requires_approval`, `:disabled` y lectura de pendientes).
- Duplicación aceptada: `AdminGroupComponents` y `MembersComponents` conservan por separado la sección de personas y la tarjeta de registro; lo común vive en `GroupRosterComponents`.
