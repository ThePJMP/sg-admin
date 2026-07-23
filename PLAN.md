# PLAN.md — Gestión de Grupos Pequeños (Prototipo)

## Objetivo

Primer prototipo funcional para gestionar la jerarquía **Red > Zona > Grupo Pequeño > Miembro**,
con foco en un único caso de uso end-to-end: **tomar asistencia semanal** a las reuniones de
un grupo pequeño, y que encargados de zona/red puedan ver un dashboard comparativo de asistencia.

Interfaz: Phoenix LiveView. La API JSON:API (`ash_json_api_router.ex`) queda disponible pero
fuera de alcance de este entregable.

## Estado actual del proyecto (verificado)

- Autenticación ya implementada con `AshAuthentication` + magic link (`SgAdmin.Accounts.User`,
  `SgAdmin.Accounts.Token`). `User` solo tiene `:email` — sin nombre ni rol.
- No existe todavía ningún dominio de negocio (grupos, zonas, redes, asistencia).

## Modelo de dominio

### Dominio `SgAdmin.Accounts` (extender)

**`SgAdmin.Accounts.Profile`** (nuevo, 1:1 con `User`)
- `name` (string, requerido)
- `phone` (string, opcional)
- `belongs_to :user`

Roles y asignaciones no viven como un campo enum en `Profile`, sino como relaciones
muchos-a-muchos explícitas (una persona puede tener varios roles/asignaciones a la vez):

- `SgAdmin.Groups.GroupLeader` (join: profile ↔ group)
- `SgAdmin.Groups.ZoneLeader` (join: profile ↔ zone)
- `SgAdmin.Groups.NetworkLeader` (join: profile ↔ network)
- Flag simple `Profile.admin?` (boolean) para el rol de administrador global, sin tabla de asignación.

### Dominio nuevo `SgAdmin.Groups`

**`Network`**
- `name` (string, requerido)
- `has_many :zones`
- `many_to_many :leaders, Profile, through: NetworkLeader`

**`Zone`**
- `name` (string, requerido)
- `belongs_to :network` (**requerido** — según lo acordado, la jerarquía es obligatoria desde el inicio)
- `has_many :groups`
- `many_to_many :leaders, Profile, through: ZoneLeader`

**`Group`** (grupo pequeño)
- `name` (string, requerido)
- `belongs_to :zone` (**requerido**)
- `has_many :members`
- `has_many :meetings`
- `many_to_many :leaders, Profile, through: GroupLeader`

**`Member`**
- `name` (string, requerido)
- `phone` (string, opcional)
- `email` (string, opcional)
- `active?` (boolean, default `true`)
- `belongs_to :group`

**`Meeting`** (reunión semanal)
- `week_date` (date, requerido) — fecha del lunes/domingo de referencia de esa semana
- `visitor_count` (integer, default `0`) — conteo simple de visitas, sin registrar identidad
- `belongs_to :group`
- `has_many :attendances`
- Identidad única `[:group_id, :week_date]` — evita duplicar la reunión de una misma semana
- Acción `get_or_create_current` (o similar): dado un `group_id`, busca la reunión de la semana
  calendario actual o la crea si no existe. Es el mecanismo de "generación automática por semana".

**`Attendance`**
- `present?` (boolean, requerido)
- `belongs_to :meeting`
- `belongs_to :member`
- Identidad única `[:meeting_id, :member_id]`
- Al crear una `Meeting`, se generan automáticamente registros `Attendance` para cada `Member`
  activo del grupo (default `present?: false`), de forma que la pantalla de captura solo
  necesita marcar/desmarcar, no crear filas.

## Autorización (Ash Policies)

Jerarquía simple por rol, resuelta vía las relaciones `leaders` de arriba:

- **Admin** (`Profile.admin? == true`): acceso total.
- **Encargado de red**: acceso de lectura/escritura a su `Network` y, en cascada, a todas sus
  `Zone` → `Group` → `Member`/`Meeting`/`Attendance`.
- **Encargado de zona**: igual que el anterior pero acotado a su `Zone` → `Group`s.
- **Líder de grupo**: acceso de lectura/escritura únicamente a su(s) `Group`(s): miembros,
  reuniones y asistencia.

Las políticas se implementan como checks Ash reutilizables (ej. `actor_leads_group?`,
`actor_manages_zone?`, `actor_manages_network?`) que recorren la cadena de relaciones,
en vez de duplicar lógica de "cascada" en cada recurso.

## Flujos LiveView (alcance del prototipo)

1. **Login** — ya existe (magic link).
2. **Onboarding de Profile** — si el `User` autenticado no tiene `Profile`, se le pide nombre
   antes de continuar (mínimo para no romper el flujo; alta de roles/asignaciones la hace un admin).
3. **Home / selector de grupo** — si el actor lidera más de un grupo, elige cuál; si lidera uno solo, entra directo.
4. **Tomar asistencia** (`/groups/:id/attendance`)
   - Resuelve/crea la `Meeting` de la semana actual para ese grupo.
   - Lista de miembros activos con checkbox presente/ausente.
   - Campo numérico para `visitor_count`.
   - Guardar actualiza los `Attendance` existentes (no crea filas nuevas).
5. **Miembros del grupo** (`/groups/:id/members`) — CRUD simple: alta, edición, marcar inactivo.
6. **Dashboard por zona/red** (`/zones/:id` y `/networks/:id`)
   - % de asistencia por grupo en las últimas N semanas (tabla simple, sin gráficas elaboradas).
   - Se calcula como `count(present) / count(attendances)` por `Meeting`, agregado por `Group`.
7. **Administración de catálogo** (solo admin): CRUD de `Network`, `Zone`, `Group`, y asignación
   de líderes/encargados (gestión de las tablas join).

## Fuera de alcance (explícitamente pospuesto)

- Notas de reunión / tema tratado.
- Registro nominal de visitas (solo conteo).
- Permisos por asignación explícita fuera de la jerarquía (ej. delegar un grupo puntual sin ser líder formal).
- Exposición vía JSON:API del dominio de grupos.
- Historial de cambios de grupo de un miembro, notas pastorales, reportes avanzados/gráficas.

## Estrategia de testing

Se requieren tests en cada paso, pero enfocados en lo que tiene lógica real —no cobertura
exhaustiva de CRUD trivial, que Ash ya cubre por defecto:

- **Characterization tests** sobre `User`/`Accounts` existente antes de extenderlo
  (`sign_in_with_magic_link`, `get_by_email`, identidad única de `email`), para fijar el
  comportamiento actual antes de tocar el dominio.
- **Policies de jerarquía** (admin/red/zona/líder): tests por rol confirmando que cada actor
  ve y edita exactamente lo que debe — es el área con más riesgo de bug de seguridad.
- **Reglas de negocio no triviales**: generación automática de `Meeting`/`get_or_create_current`,
  creación automática de `Attendance` al crear una `Meeting`, identidades únicas
  (`[:group_id, :week_date]`, `[:meeting_id, :member_id]`).
- **LiveView**: prueba manual en navegador de cada flujo nuevo; test automatizado de LiveView
  reservado para el flujo crítico (tomar asistencia), no para cada pantalla de administración.
- Disciplina general (según reglas de refactor del usuario): tests en verde antes de avanzar al
  siguiente paso del plan; si un cambio deja la suite en rojo, revertir ese paso y reportar por qué.

## Plan de implementación (pasos, cada uno commiteado y con suite verde)

1. ✅ `Profile` + extensión de `Accounts` (migración, tests de characterization sobre `User` existente).
2. ✅ Dominio `SgAdmin.Groups`: `Network`, `Zone`, `Group`, `Member` (CRUD básico, sin policies finas aún — bypass admin).
3. ✅ Tablas join de liderazgo: `NetworkLeader`, `ZoneLeader`, `GroupLeader` (`many_to_many :leaders` en
   `Network`/`Zone`/`Group`; sigue el mismo patrón bypass-admin de los demás recursos).
4. ✅ Políticas Ash de jerarquía: check reutilizable y parametrizado `SgAdmin.Groups.Checks.ActorManagesVia`
   (recibe una lista de `paths` de relaciones hasta `leaders`, usa `exists/2` con path dinámico vía
   pin — mismo patrón que el check built-in `RelatesToActorVia` de Ash) que cascadea
   red → zona → grupo → miembro/reunión/asistencia; `create` de `Network`/`Zone`/`Group` sigue
   restringido a admin (no hay liderazgo posible antes de que exista el recurso); tests por rol
   confirmando acceso y ausencia de fugas entre ramas hermanas.
5. ✅ `Meeting` + `Attendance`: identidades únicas `[:group_id, :week_date]` y `[:meeting_id, :member_id]`;
   `SgAdmin.Groups.Changes.GenerateAttendances` crea automáticamente una `Attendance` por cada
   `Member` activo del grupo al crear una `Meeting`; acción genérica `get_or_create_current`
   (`SgAdmin.Groups.Actions.GetOrCreateCurrentMeeting`) resuelve la reunión de la semana ISO actual
   (lunes-domingo) o la crea; policies reutilizan `ActorManagesVia` con paths vía `group`/`meeting.group`.
6. ✅ LiveView: tomar asistencia (flujo principal, probado en navegador). Ruta `/groups/:id/attendance`,
   con `HomeLive` (`/`) como selector de grupo y `OnboardingLive` (`/onboarding`) para crear el
   `Profile` inicial; nuevo `on_mount :ensure_profile` en `LiveUserAuth` fuerza el onboarding.
   Se detectó y corrigió un hueco de policy de paso 5: `get_or_create_current` es una acción
   genérica (`action.type == :action`), no cae bajo `action_type([:create, :update, :destroy])`
   y quedaba denegada para actores no-admin; se agregó `Checks.ActorManagesGroupArgument`
   (un `SimpleCheck` que resuelve el liderazgo desde el argumento `group_id`, ya que no hay
   registro/changeset sobre el cual filtrar como en `ActorManagesVia`) — **siguiente paso**.
7. ✅ LiveView: CRUD de miembros. Ruta `/groups/:id/members` (alta, edición inline, marcar
   inactivo/reactivar); code interfaces con argumento fijo (`form_to_create_member(group_id, ...)`,
   `form_to_update_member(member, ...)`) siguiendo el mismo patrón del fix de onboarding, para no
   depender de params del cliente para `group_id`. Dos formularios `AshPhoenix.Form` en la misma
   página (alta + edición) requieren `as:` distinto en cada uno para evitar ids duplicados —
   importante: `as:` debe pasarse a `for_create`/`for_update` (o al code interface), no a
   `to_form/2`, porque la implementación de `Phoenix.HTML.FormData` para `AshPhoenix.Form` ignora
   `opts[:as]` y usa siempre `form.name`. Confirmado con tests que las políticas de escritura
   (`ActorManagesVia`) se aplican también desde la LiveView y no solo a nivel de recurso: un líder
   de otro grupo puede *ver* el roster (lectura abierta a cualquier actor autenticado) pero no
   puede `toggle_active` sobre un miembro ajeno (`Ash.Error.Forbidden`, capturado en el test vía
   `ExUnit.CaptureLog` + `catch_exit/1` ya que el error tumba el proceso LiveView en vez de
   propagarse como raise directo al proceso de test).
8. ✅ LiveView: administración de usuarios y liderazgo (adelantado del paso 9 original). Ruta
   `/admin/users`, solo accesible para admin (`on_mount :ensure_admin` en `LiveUserAuth`, nuevo
   `live_session :admin_routes`). Edición de `Profile` (nombre, teléfono, flag `admin`) y
   asignación/remoción de liderazgo sobre `Network`/`Zone`/`Group` con checkboxes inline por fila
   de usuario (toggle create/destroy directo sobre `NetworkLeader`/`ZoneLeader`/`GroupLeader`,
   sin `AshPhoenix.Form` — son mutaciones simples sin validación compleja). Se detectó y corrigió
   un hueco de policy: `Profile`'s `[:create, :update, :destroy]` solo permitía
   `relates_to_actor_via(:user)` (el dueño edita su propio perfil), lo que bloqueaba a un admin
   editando el perfil de otro usuario; se agregó `bypass ActorIsAdmin` (reutilizando el check ya
   existente en `Groups.Checks`, sin dependencia real del dominio `Groups`) — characterization
   test añadido primero para confirmar el comportamiento previo antes del cambio. También se
   detectó que `User.read` no tiene policy que lo autorice para ningún actor (solo hay un bypass
   de `AshAuthenticationInteraction`, que no cubre lectura genérica); cargar `profile.user` para
   mostrar el email requiere `Ash.load!(profile, :user, authorize?: false)`, mismo patrón ya usado
   en `LiveUserAuth.on_mount(:ensure_profile, ...)`.
9. ✅ LiveView: dashboard de % asistencia por zona/red. Rutas `/zones/:id` y `/networks/:id`
   (dentro de `authenticated_routes` — la lectura ya es abierta a cualquier actor autenticado
   vía las policies existentes de `Zone`/`Network`/`Group`/`Meeting`/`Attendance`, no se necesitó
   policy nueva). Cálculo extraído a `SgAdmin.Groups.AttendanceReport` (módulo plano, no recurso
   Ash): para cada `Group` toma sus últimas N `Meeting` (`sort: [week_date: :desc], limit: N`,
   default 8) con `load: [:attendances]` y calcula `% = present / total` en Elixir — se optó por
   esto en vez de agregar `calculations`/`aggregates` a los recursos Ash por ser una tabla simple
   de N semanas fijas, sin necesidad real de agregación a nivel de query. `ZoneDashboardLive`
   muestra grupos × semanas + columna de promedio; `NetworkDashboardLive` muestra un promedio por
   zona con link de "Ver detalle" hacia `/zones/:id` (agregado con drill-down, no todo en una
   tabla). Nota: `Enum.sort_by(&1.week_date)` no ordena `Date` correctamente sin pasar el módulo
   de comparación explícito — se necesita `Enum.sort_by(&1.week_date, Date)`.
10. ✅ LiveView: resto de administración de catálogo (alta/edición/eliminación de
    `Network`/`Zone`/`Group` en sí, más allá de la asignación de líderes ya cubierta en el
    paso 8). Ruta `/admin/catalog`, solo admin (`on_mount :ensure_admin`, mismo `live_session
    :admin_routes` de `AdminUsersLive`). `AdminCatalogLive` usa `<form>` HTML plano + llamadas
    directas a Ash (sin `AshPhoenix.Form`): los campos son solo `name` (string requerido), sin
    validación compleja que justifique el overhead, y además cada nivel necesita un formulario
    de creación *por cada padre existente* ("nueva zona en {red}"), que no se lleva bien con una
    sola instancia de `AshPhoenix.Form` compartida en el socket — mismo razonamiento que los
    toggles de liderazgo del paso 8. `define`s nuevos en el dominio: `create_zone`/`create_group`
    llevan `args: [:network_id]`/`args: [:zone_id]` como argumento fijo del padre (mismo patrón
    de `create_member(group_id, ...)`), para no depender de params del cliente. Caso borde
    confirmado manualmente: eliminar una `Network`/`Zone` con dependientes falla por la foreign
    key de Postgres (sin `on_delete` explícito en la migración ⇒ `NO ACTION`) y hoy **tumba el
    proceso LiveView** (`Ash.Error.Invalid` "would leave records behind") en vez de mostrar un
    flash amigable — comportamiento aceptado tal cual para este prototipo, consistente con cómo
    ya se maneja el `Ash.Error.Forbidden` en `MembersLive`.

Cada paso sigue la disciplina de characterization tests → refactor pequeño → suite verde →
commit, con dry-run de migraciones antes de aplicarlas, según las reglas de este proyecto.

## Decisiones abiertas para revisar después del prototipo

- ✅ "Semana calendario" = lunes a domingo (ISO 8601). `week_date` guarda el lunes de esa semana;
  `get_or_create_current` usa `Date.beginning_of_week(Date.utc_today())`.

## Visión futura: escalar a CMS de iglesia (discipulado, otras actividades, multi-tenant)

> **🚧 EN IMPLEMENTACIÓN (iniciado 2026-07-23):** se decidió adelantar esta migración ahora en
> vez de dejarla como visión a futuro. Un agente en background (worktree aislado) está ejecutando
> los 3 commits descritos abajo (Organization → Group→Activity → Member/GroupLeader→Membership),
> cada uno con suite verde. Si retomas este trabajo en otra sesión y no ves el resultado: revisa
> `git worktree list` / `git branch` por una rama de esta tarea antes de rehacer el análisis —
> las decisiones de diseño ya están cerradas (ver detalle abajo), no hace falta volver a discutirlas.
> Puntos que el agente debía reportar explícitamente al terminar (verificar que se cumplieron):
> 1. `Member.email` se elimina sin reemplazo (no hay datos reales que preservar).
> 2. Cambio de comportamiento: los `Membership` con rol `:leader` ahora también generan fila de
>    `Attendance` al crear una `Meeting` (antes solo los `Member` planos la tenían).
> 3. Regresión de UX en `members_live.ex`: agregar a alguien a una actividad ahora requiere que ya
>    exista un `Profile` (se elige de una lista), en vez de escribir un nombre libremente — es
>    consecuencia de que `Membership belongs_to :profile`. Marcado como trade-off conocido, no
>    resuelto automáticamente (posible seguimiento: alta rápida de `Profile` inline).
> 4. Las 3 migraciones deben haberse dry-runneado y confirmado reversibles (`mix ecto.rollback`).

Nada de esto era, originalmente, parte del alcance de este prototipo. Se documentó primero para
que el modelo (`Network > Zone > Group > Member`) no tomara decisiones que lo hicieran costoso
después, y ahora se está implementando. Ver detalle exacto de la decisión de diseño de
`Membership` unificado (vs. mantener `GroupLeader`/`ZoneLeader`/`NetworkLeader` separadas) más
abajo en "Generalizar `Group` y `Member`" — quedó confirmado: **una sola tabla `Membership`**
(`profile_id`, `activity_id`, `role` enum `:member | :leader`), no tablas separadas por nivel.
Solo `Group` se generaliza a `Activity` por ahora; `Network`/`Zone` quedan iguales (ver
justificación abajo).

### `Organization` como raíz de la jerarquía

- Introducir `SgAdmin.Groups.Organization` (o `SgAdmin.Accounts.Organization`) como nivel por
  encima de `Network`: `Network belongs_to :organization` (requerido).
- Aunque hoy solo exista una fila, agregar la FK desde el día uno es mucho más barato que migrar
  datos y relaciones después con producción real en curso.
- Sienta la base para multi-tenant sin implementarlo: **no** activar multitenancy de Ash todavía
  (ni `attribute` strategy ni schemas separados en Postgres). Postergar esa decisión hasta conocer
  el caso real (¿una iglesia con sedes, aislamiento laxo? ¿SaaS multi-iglesia, aislamiento
  estricto?) — son estrategias muy distintas y activarla después es config sobre los resources
  existentes, no reescritura del dominio.
- `SgAdmin.Groups.Checks.ActorManagesVia` sigue funcionando igual: la cascada de `paths` solo gana
  un eslabón más (`organization` → `network` → `zone` → `group`), sin cambiar el check en sí.

### Generalizar `Group` y `Member`

- Hoy `Member belongs_to :group` es una relación fija 1-a-muchos: una persona solo puede ser
  miembro de un grupo pequeño. Discipulado, ministerios u otras actividades necesitan que una
  misma persona participe en varias cosas de distinto tipo a la vez (grupo pequeño + célula de
  discipulado + servir en alabanza, por ejemplo).
- Dirección propuesta: separar identidad de persona (fusionar `Member` en `Profile`, que ya
  existe y es 1:1 con `User`) de la membresía en sí, que pasa a ser una relación independiente
  (ej. `SgAdmin.CMS.Membership`, join entre `Profile` y la actividad) en vez de un `belongs_to`
  fijo dentro de `Member`.
- En paralelo, generalizar `Group` a un concepto tipo `Activity`/`Ministry` con un campo `type`
  (grupo pequeño, discipulado, evento, etc.), de forma que `Meeting`/`Attendance` — hoy acoplados
  específicamente a `Group` con `week_date` semanal — se vuelvan un `Session` genérico reutilizable
  por cualquier tipo de actividad nueva, en vez de reimplementar asistencia por cada dominio.
- La jerarquía Red > Zona > Grupo es específica de grupos pequeños; otras actividades
  probablemente no calzan ahí. La autorización debería poder expresar "actor gestiona esta
  actividad" de forma más flexible que la cadena fija actual — reutilizando `ActorManagesVia` con
  otros `paths`, no reescribiéndolo.
- El patrón `Profile` separado de `User` + roles como joins many-to-many (no enum en un campo) ya
  es correcto para este escenario de múltiples roles simultáneos en múltiples ministerios — no
  requiere cambios, solo extender el mismo patrón a los nuevos dominios.
