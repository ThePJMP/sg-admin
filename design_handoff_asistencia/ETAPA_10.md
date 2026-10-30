# Etapa 10 · Seguimiento por ciclos: rutas, casos y cierre — plan

Nace de un análisis de arquitectura (1 oct 2026) sobre cómo seguir a los
**nuevos creyentes** desde la celebración hasta cerrar el ciclo, sin
amarrar el sistema a las reglas de una iglesia en particular. Es una
decisión de producto posterior a la Etapa 9; **asume 9a–9e mergeadas**.

> **Estado:** 10a, 10b y 10c implementadas (1–2 oct 2026). Las desviaciones
> respecto a este plan están en §11 y §12. 10d en curso: el reporte semanal
> está hecho (ver «10d · reporte semanal»), igual que los plazos y envejecidos
> (ver «10d · plazos y envejecidos») y las tareas plantilla (ver «10d · tareas
> por paso») y el tablero de métricas (ver «10d · métricas»). **10d completa.**

Misma disciplina de siempre: nada de nombres hardcodeados
(`memory/feedback_no_hardcoded_group_type_names.md`). Lo configurable vive
por `Organization`; el código solo ramifica por **banderas y tipos de un
vocabulario cerrado**, nunca por el nombre de una ruta, etapa o motivo.

---

## 1. Problema

La Etapa 9a modeló el embudo como dos atributos sueltos en `Profile`
(`consolidation_stage_id`, `follow_up_owner_id`). Alcanza para un tablero,
no para seguir un ciclo:

1. **No hay "cierre".** `stage_id = nil` mezcla "nunca entró" con "ya
   terminó". No se puede saber cuántos cerraron, cuándo ni por qué.
2. **No hay ciclo.** Visita → nuevo creyente → se enfría → se retoma: un
   solo `stage_id` pierde los ciclos anteriores y no hay qué medir.
3. **No hay criterios de cierre.** Las etapas dicen dónde está la persona,
   no qué debe cumplir para cerrar.
4. **No hay origen ni plazos.** No queda en qué celebración decidió ni
   cuánto lleva sin contacto. Ahí es donde se pierden las personas.
5. **Roles que hoy no existen.** Quien captura la decisión (equipo de
   consolidación) y quien cierra (coordinador) no son líderes del
   subárbol; las políticas de alcance actuales no los cubren.

## 2. Decisiones tomadas

| Pregunta | Decisión |
|---|---|
| ¿Quién es el responsable? | Vive en el **caso** (`FollowUpCase.owner_id`), reasignable durante el ciclo. Cada cambio autogenera `Activity{kind: :handoff}`. |
| ¿Y `Profile.follow_up_owner_id`? | Se mantiene para personas **sin** caso abierto (CRM general de 9a). Con un caso abierto, el caso manda y la acción de caso sincroniza el atributo del perfil para que `Personas`/`Home` no se desfasen. |
| ¿Criterios de cierre? | Por **ruta** (`ClosureCriterion.track_id`). |
| ¿Quién cierra? | El **coordinador** de la ruta. El líder *propone* el cierre; el coordinador aprueba o devuelve. También puede cerrar por excepción, con motivo obligatorio. |
| ¿Quién captura? | El **equipo de consolidación** (miembros de la ruta con rol `:capture`), desde una pantalla **autenticada**. **No hay endpoint público nuevo** → sin superficie de ataque adicional. |
| ¿Cuántos casos abiertos por persona? | Uno por `(profile, track)`. Una persona puede estar en rutas distintas a la vez. |
| ¿Cómo se sabe qué cuenta como "éxito"? | `ClosureReason.outcome` (`:success`/`:lost`/`:other`): una bandera, no un nombre. |

## 3. Modelo

Todo en `SgAdmin.Groups` (la autorización se apoya en el árbol de
grupos). `ash_paper_trail` + `ash_archival` en los recursos configurables,
como `ConsolidationStage`.

### 3.1 Recursos nuevos

```elixir
# FollowUpTrack — "Nuevo creyente", "Visita", ... (por Organization)
attribute :name, :string, allow_nil?: false
attribute :position, :integer, allow_nil?: false, default: 0
belongs_to :organization, Organization, allow_nil?: false
identity :unique_name_per_organization, [:organization_id, :name]  # where archived_at is nil
has_many :stages, ConsolidationStage
has_many :criteria, ClosureCriterion
has_many :closure_reasons, ClosureReason
has_many :team, TrackTeamMember

# TrackTeamMember — quién opera la ruta
belongs_to :track, FollowUpTrack, allow_nil?: false
belongs_to :profile, Accounts.Profile, allow_nil?: false
attribute :role, :atom, constraints: [one_of: [:coordinator, :capture]], allow_nil?: false
identity :unique_track_profile, [:track_id, :profile_id]
# OJO: `:coordinator` aquí NO es Membership.role :coordinator (rol dentro de un grupo).

# ClosureReason — catálogo por ruta (Integrado, Se mudó, Sin respuesta, ...)
belongs_to :track, FollowUpTrack, allow_nil?: false
attribute :name, :string, allow_nil?: false
attribute :outcome, :atom, constraints: [one_of: [:success, :lost, :other]], allow_nil?: false
attribute :position, :integer

# FollowUpCase — una persona, una ruta, un ciclo
belongs_to :profile, Accounts.Profile, allow_nil?: false
belongs_to :track, FollowUpTrack, allow_nil?: false
belongs_to :stage, ConsolidationStage, allow_nil?: false
belongs_to :owner, Accounts.Profile                       # nil = bandeja "Sin asignar"
belongs_to :opened_by, Accounts.Profile
belongs_to :source_event, Event                           # celebración de origen, opcional
attribute :source_note, :string                           # "¿cómo llegó?", texto libre
attribute :status, :atom, constraints: [one_of: [:open, :closure_requested, :closed]], default: :open
attribute :opened_at, :utc_datetime_usec, allow_nil?: false
attribute :closure_requested_at, :utc_datetime_usec
belongs_to :closure_requested_by, Accounts.Profile
attribute :closed_at, :utc_datetime_usec
belongs_to :closed_by, Accounts.Profile
belongs_to :closure_reason, ClosureReason
attribute :closure_note, :string
attribute :closure_snapshot, :map                         # criterios y su estado al cerrar (auditoría)
identity :one_open_case_per_profile_track, [:profile_id, :track_id],
  where: expr(status != :closed)
```

`opened_at` es la fecha de la decisión, editable al capturar (la
celebración fue el domingo, se captura el lunes). Todo el reporte de
tiempos cuelga de ahí.

### 3.2 Cambios a recursos existentes

```elixir
# consolidation_stages
belongs_to :track, FollowUpTrack, allow_nil?: false   # tras backfill

# activities
belongs_to :follow_up_case, FollowUpCase               # anotación, NO target (SingleTarget no cambia)
# kinds nuevos: :case_opened, :case_closed (autogenerados, status :done)

# profiles
# consolidation_stage_id → deprecado; se deriva del caso abierto (ver §7 migración)
```

`stage_change` y `handoff` empiezan a llevar `follow_up_case_id`. El
timeline del perfil sigue mostrando todo; el detalle de un caso filtra por
ese FK.

### 3.3 Criterios de cierre — vocabulario cerrado

```elixir
# ClosureCriterion
belongs_to :track, FollowUpTrack, allow_nil?: false
attribute :kind, :atom, constraints: [one_of: [:attendance, :membership, :activity_count, :time_elapsed, :manual_check]]
attribute :label, :string, allow_nil?: false     # "Asistió 3 veces", "Curso de bautismo"
attribute :params, :map                          # validado por kind (ver abajo)
attribute :required?, :boolean, default: true
attribute :position, :integer
```

| `kind` | `params` | Evaluación |
|---|---|---|
| `:attendance` | `count`, `weeks`, `event_ids` opcional (default: eventos con `defines_presence?`) | Automática, sobre `Attendance` desde `opened_at` |
| `:membership` | `group_type_id` | Automática: membresía activa y aprobada en un grupo de ese tipo (`kind :member` o `:guest` según `counts_guests?`) |
| `:activity_count` | `count`, `kinds` (subconjunto de call/visit/message) | Automática, sobre `Activity` del perfil desde `opened_at` |
| `:time_elapsed` | `days` | Automática: `now - opened_at` |
| `:manual_check` | — | Un líder lo marca (`CaseCheck`) |

```elixir
# CaseCheck — marca de un criterio manual
belongs_to :follow_up_case, FollowUpCase, allow_nil?: false
belongs_to :criterion, ClosureCriterion, allow_nil?: false
belongs_to :checked_by, Accounts.Profile
attribute :checked_at, :utc_datetime_usec
attribute :note, :string
identity :unique_case_criterion, [:follow_up_case_id, :criterion_id]
```

Los criterios automáticos **no se persisten**: los evalúa
`SgAdmin.Groups.CaseCriteria.evaluate(case)` (módulo puro, mismo patrón
que `AttendanceAlerts`) y devuelve `[%{criterion, met?, progress}]`.
Persistirlos crearía datos derivables que se desfasan. Al cerrar se guarda
el resultado en `closure_snapshot`, porque los criterios de la ruta pueden
cambiar después y el historial debe reflejar lo que se exigía entonces.

Los parámetros se validan por `kind` en una `Validation` única; un `kind`
nuevo requiere código (cerrado a propósito: es el equilibrio entre
flexibilidad y poder rastrear).

## 4. Máquina de estados del caso

```
        open ──(propose_closure)──► closure_requested
         ▲  ▲                            │
         │  └────(return_to_owner)───────┤
         │                               │
         └──────(reopen)──────┐   (approve_closure / close_by_exception)
                              │          ▼
                              └──────── closed
```

| Acción | Quién | Condición |
|---|---|---|
| `open` (create) | Equipo `:capture`, coordinador; líderes dentro de su subárbol | Ruta activa; sin otro caso abierto en la misma ruta; etapa inicial = primera etapa activa de la ruta |
| `assign_owner` | Coordinador de la ruta | `owner` debe ser un perfil con `Membership` activa y rol `:leader`/`:sub_leader`/`:coordinator` (validación `OwnerEligible`); autogenera `:handoff` |
| `reassign_owner` | Coordinador, **o** el dueño actual a alguien de su subárbol | Igual; sincroniza `Profile.follow_up_owner_id` |
| `set_stage` | Dueño, líderes que gestionan al perfil, coordinador | Etapa de la misma ruta; autogenera `:stage_change` |
| `check` / `uncheck` criterio manual | Dueño y líderes que gestionan al perfil | Solo `:manual_check` |
| `propose_closure` | Dueño y líderes que gestionan al perfil | Todos los criterios `required?` cumplidos; pasa a `:closure_requested` |
| `return_to_owner` | Coordinador | Vuelve a `:open` con nota obligatoria |
| `approve_closure` | Coordinador | Desde `:closure_requested`; exige `closure_reason`; guarda snapshot |
| `close_by_exception` | Coordinador | Desde `:open` sin cumplir criterios; `closure_reason` + `closure_note` obligatorios; se marca en el snapshot |
| `reopen` | Coordinador | Desde `:closed`; crea un caso nuevo si ya hay otro abierto → falla |

Cada transición autogenera `Activity` (`:case_opened`, `:handoff`,
`:stage_change`, `:case_closed`) con cuerpo redactado; igual que en 9a, el
`kind` se fuerza por código, nunca desde un formulario.

## 5. Autorización

Dos checks nuevos, ambos `SimpleCheck`, en el estilo de
`ActorManagesProfileGroups`:

- **`ActorOnTrackTeam`** (`role: :coordinator | :capture | :any`): el actor
  tiene una fila en `TrackTeamMember` de la ruta del caso (o de la ruta
  indicada en el changeset al abrir).
- **`ActorManagesCaseProfile`**: envuelve `ActorManagesProfileGroups`
  resolviendo el perfil desde el caso (`profile_id`).

Políticas de `FollowUpCase`:

- `bypass ActorIsAdmin`.
- `read`: equipo de la ruta (cualquier rol) **o** `ActorManagesCaseProfile`
  **o** el actor es el dueño. El equipo ve **todos** los casos de su ruta
  aunque estén fuera de su subárbol (es su trabajo); un líder ve solo su
  subárbol.
- `create`: equipo (`:coordinator` o `:capture`) **o** `ActorManagesProfileGroups`
  sobre el perfil.
- `assign_owner`, `return_to_owner`, `approve_closure`, `close_by_exception`,
  `reopen`: `ActorOnTrackTeam(:coordinator)`.
- `reassign_owner`: coordinador **o** el actor es el dueño actual.
- `set_stage`, `check`, `propose_closure`: dueño, `ActorManagesCaseProfile`
  o coordinador.

`FollowUpTrack`, `ClosureReason`, `ClosureCriterion`, `TrackTeamMember`:
admin-only para escribir, lectura abierta (patrón `GroupType`/`Title`/
`ConsolidationStage`).

**Privacidad:** el equipo de captura ve nombre, teléfono y estado de los
casos de su ruta, no el perfil completo (`get_for_detail` sigue gated por
`ActorManagesProfileGroups`). Los criterios `:manual_check` y las notas de
cierre solo son visibles para quien puede leer el caso.

## 6. UI

### 6a. Captura — `CapturaLive` (`/consolidacion/captura`) · mobile-first

Pensada para usarse de pie, en el pasillo, tras la celebración.

- Solo accesible a miembros del equipo de alguna ruta (y admin).
- Campos: ruta (preseleccionada si el actor solo está en una), nombre,
  apellido, teléfono, celebración de origen (selector de eventos recientes,
  default el más reciente), nota opcional, fecha de decisión (default hoy).
- **Dedupe antes de crear:** al teclear teléfono/nombre muestra
  coincidencias de `Profile` existentes ("¿es esta persona?") y permite
  abrir el caso sobre el perfil existente; si no, crea el perfil
  (`create_roster_member`) y el caso. Evita multiplicar duplicados que
  luego haya que `merge_into`.
- Lista de "capturados hoy" con corrección rápida (editar nota, deshacer
  por el mismo capturista dentro de una ventana corta).
- Sin dueño al capturar: cae en la bandeja del coordinador. Un capturista
  que conozca al líder puede sugerirlo (`suggested_owner_id`, solo dato
  informativo; la asignación real es del coordinador).

### 6b. Bandeja y tablero del coordinador — `ConsolidacionLive` · ampliada

- Selector de **ruta** arriba; las columnas son las etapas de esa ruta
  (ya existe el Kanban; solo se filtra por ruta y lee de `FollowUpCase`).
- Carriles/filtros nuevos para el coordinador: **Sin asignar**, **Cierre
  solicitado**, **Envejecidos** (sin actividad en N días; N configurable
  en 10d).
- Acción masiva "Asignar a…" sobre Sin asignar. El selector de dueño lista
  solo perfiles elegibles (`OwnerEligible`) con su grupo al lado.
- Vista del líder: igual que hoy, acotada a su subárbol; ve los casos
  donde es dueño o gestiona al perfil.

### 6c. Detalle del caso — `CasoLive` (`/consolidacion/casos/:id`)

- Cabecera: persona, ruta, etapa, dueño, origen, antigüedad.
- **Checklist de cierre:** criterios con estado (✓ / progreso `2 de 3
  asistencias` / pendiente); los manuales con casilla y quién/cuándo.
- Línea de tiempo del caso (`Activity` con `follow_up_case_id`).
- Acciones según rol: "Proponer cierre" (habilitado solo si los requeridos
  están cumplidos), "Aprobar / Devolver / Cerrar por excepción"
  (coordinador, con selector de motivo del catálogo).
- El bloque "Seguimiento" de `ProfileLive` pasa a listar los casos de la
  persona (abierto + historial) con enlace a `CasoLive`.

### 6d. Admin — `/admin/consolidacion` ampliado

- Rutas (CRUD, orden, archivar), etapas por ruta, motivos de cierre por
  ruta, criterios de cierre por ruta, y equipo (coordinadores y captura)
  por ruta. Todo sobre Cinder como las demás pantallas
  (`memory/admin_tables_on_cinder.md`).
- Plantilla inicial en `OrganizationSeed`: una ruta "Nuevo creyente" con
  las etapas actuales y 3–4 motivos de cierre; criterios vacíos para que
  cada iglesia defina los suyos.

## 7. Migración desde 9a

Una migración de esquema y un backfill separados (patrón de
`backfill_activity_participants`):

1. Crear tablas nuevas; `consolidation_stages.track_id` nullable al inicio.
2. Por cada `Organization`: crear una `FollowUpTrack` "Consolidación"
   (nombre editable) y colgar de ella todas sus etapas existentes.
3. Por cada `Profile` con `consolidation_stage_id`: crear un
   `FollowUpCase` `:open` con `stage_id` = esa etapa, `owner_id` =
   `follow_up_owner_id`, `opened_at` = `inserted_at` del perfil (o de su
   primer `:stage_change`, si existe, que es más fiel).
4. `track_id` pasa a `allow_nil?: false`.
5. `Profile.consolidation_stage_id` queda deprecado: la UI y
   `NetworkPeople` leen del caso abierto; la columna se elimina en una
   migración posterior, una vez verificado en producción.
6. `create_public_signup` (9b) abre un `FollowUpCase` en la ruta marcada
   como destino del alta pública (`FollowUpTrack.public_signup_default?`,
   bandera única por organización) en vez de fijar la etapa del perfil.

## 8. Reparto en sub-etapas

### 10a · Rutas, casos y cierre con motivo · **migración**
`FollowUpTrack`, `FollowUpCase`, `ClosureReason`, `TrackTeamMember`,
`stage.track_id`, `Activity.follow_up_case_id` + kinds, checks de
autorización, máquina de estados **sin criterios** (`propose_closure`
solo exige estar `:open`), migración/backfill de §7, `ConsolidacionLive` y
`ProfileLive` leyendo del caso, admin de rutas/etapas/motivos/equipo.
**Aceptación:** los perfiles que estaban en el embudo aparecen como casos
abiertos con su etapa y responsable; un líder propone el cierre, el
coordinador lo aprueba con motivo y el caso desaparece del tablero pero
queda en el historial del perfil; un líder no puede aprobar su propio
cierre; reasignar el dueño deja un `:handoff` en el timeline.

### 10b · Captura y bandeja de asignación · sin esquema nuevo (salvo `suggested_owner_id`)
`CapturaLive` con dedupe, bandeja "Sin asignar", asignación individual y
masiva con `OwnerEligible`.
**Aceptación:** una capturista del equipo registra a alguien de una
celebración y el caso aparece en "Sin asignar" del coordinador; si el
teléfono ya existe, se le ofrece usar el perfil existente; la capturista
no puede ver casos de otra ruta ni abrir perfiles completos; el
coordinador asigna a un líder elegible y a uno no elegible falla.

### 10c · Criterios de cierre · **migración**
`ClosureCriterion`, `CaseCheck`, `CaseCriteria.evaluate/1`, checklist en
`CasoLive`, `propose_closure` condicionado, `closure_snapshot`, admin de
criterios.
**Aceptación:** con criterio "3 asistencias en 6 semanas" el caso muestra
`2 de 3` y no deja proponer el cierre hasta la tercera asistencia; un
criterio manual lo marca el líder con su nombre y fecha; cambiar los
criterios de la ruta no altera el snapshot de casos ya cerrados; el
coordinador puede cerrar por excepción solo con motivo y nota, y queda
marcado como excepción en el historial.

### 10d · Plazos, tareas plantilla y métricas · **migración menor**
- `ConsolidationStage.sla_days` (opcional) y `FollowUpTrack.aging_days`:
  alerta "caso envejecido" (misma capa LiveView que las alertas de
  asistencia; **no toca el core** de `AttendanceAlerts`).
- `StageTaskTemplate` (por etapa: texto + días relativos + a quién:
  `:owner` o `:coordinator`): al entrar a una etapa se crean las
  `Activity :task` correspondientes; el digest diario de 9d las recoge.
- Tablero de métricas por ruta: casos por celebración de origen, tiempo
  hasta el primer contacto, tiempo de ciclo, cierres por motivo y
  `outcome`, casos envejecidos.
**Aceptación:** una etapa con plazo de 3 días marca como envejecido al
caso que lo excede; al entrar a la etapa se genera la tarea del dueño con
su fecha de vencimiento; el tablero muestra la tasa de cierre `:success`
por celebración de origen.

## 9. Riesgos y vigilancia

- **Doble fuente de verdad** entre `Profile.follow_up_owner_id` y
  `FollowUpCase.owner_id`: se mitiga sincronizando desde la acción del
  caso y cubriéndolo con una prueba de invariante; el atributo del perfil
  se retira si estorba.
- **Evaluación de criterios en lectura:** cada render del tablero evalúa
  asistencias/actividades de muchos casos. Evaluar por lotes (una consulta
  por `kind` para todos los casos visibles) y no por caso; en el tablero
  mostrar solo el contador agregado, el detalle va en `CasoLive`.
- **Duplicados al capturar:** el dedupe de 6a reduce el problema pero no lo
  elimina; `merge_into` ya existe y debe conservar los casos del perfil
  absorbido (verificar al implementar 10a).
- **Roles confusos:** `TrackTeamMember.role :coordinator` ≠
  `Membership.role :coordinator`. Mantener el nombre en la UI como
  "Coordinación de la ruta" para evitar la confusión.

## 10. Abierto

- `public_signup_default?` por ruta vs. ruta elegida por grupo en el alta
  pública.
- Sugerencia automática de dueño (por zona/red de la persona) en lugar de
  asignación 100 % manual.
- Casos concurrentes en varias rutas y cómo se muestran en `Personas`.
- Plantillas de WhatsApp por etapa (continuación de 9b).
- Notificar al dueño por correo al recibir un caso asignado (reusar el
  mecanismo del digest de 9d).
- Criterio compuesto (`any_of`) además del `all_of` implícito.

---

## 11. Desviaciones de 10a respecto al plan

- **`assign_owner` no es solo de la coordinación.** Se unificó asignar y
  reasignar en una acción: la coordinación (y el admin) asigna a cualquier
  líder elegible; quien lleva el caso o gestiona a la persona, solo a sí
  mismo o a alguien de su subárbol (`Validations.OwnerAssignable`). Es el
  mismo criterio de 9a; el plan lo repartía en dos acciones.
- **Tercer `kind` de `Activity`: `:case_update`**, además de
  `:case_opened`/`:case_closed`, para "cierre propuesto", "devuelto" y
  "reabierto". Se escribe con `Activity.log_case_event`, solo desde código.
- **`ConsolidationStage` ya no tiene `organization_id`**: la organización se
  deriva de la ruta. El nombre de etapa es único por ruta.
- **`Profile.consolidation_stage_id` se conservó** (deprecada, sin
  acciones que la escriban) y no se elimina todavía; se borra en una
  migración posterior, como prevé §7.5. `Profile.set_consolidation_stage`
  desapareció.
- **`Profile.assign_follow_up_owner` se niega con un caso abierto**
  (`Validations.NoOpenFollowUpCase`) y `Profile.sync_follow_up_owner`
  (interna, sin policy) refleja el responsable del caso — el invariante de
  §9 queda garantizado por código, no solo por prueba.
- **Backfill (§7):** además de la ruta "Consolidación" por organización, se
  siembran tres motivos de cierre editables (Integrado/éxito, Sin
  respuesta/perdido, Otro). Los perfiles archivados no se migran a casos.
- **Alta pública:** abre el caso en la ruta marcada
  `public_signup_default?` (acción `set_public_signup_default`, que apaga
  las demás) o, si no hay, en la primera ruta **con etapas**; una ruta sin
  etapas se salta porque un intento fallido revertiría la transacción del
  alta entera.
- **Tablero:** sin `?ruta=` abre la primera ruta donde el actor tiene casos
  visibles, luego la primera con etapas.
- **`CasoLive` (§6c) llegó en 10a** (sin checklist de criterios, que es
  10c): detalle, línea de tiempo y todas las transiciones. La policy decide;
  la pantalla solo oculta botones.
- **Admin (§6d):** `/admin/consolidacion` pasó a "Rutas de seguimiento":
  rutas, etapas, motivos de cierre y equipo. Todavía **no** hay UI de
  criterios (10c).

### 10b

- **`CapturaLive` solo para el equipo de la ruta** (cualquier rol) y admins;
  ofrece únicamente rutas con etapas. Dedupe por teléfono (últimos 10
  dígitos contra el E.164 guardado) y por nombre+apellido (ILIKE); "Usar
  esta persona" abre el caso sobre el perfil existente. Si el caso falla
  (p. ej. ya tenía uno abierto en la ruta) la transacción revierte también
  el perfil recién creado — no quedan fichas sueltas.
- **La fecha de la decisión se guarda como mediodía local** (17:00 UTC) del
  día elegido, para que no caiga en la víspera por la zona horaria.
- **`suggested_owner_id`** en el caso (solo informativo): se muestra como
  "Sugerido: …" en la tarjeta de "Sin asignar".
- **Deshacer captura** (`FollowUpCase.undo_capture`): solo quien abrió el
  caso, durante 30 min desde `inserted_at` (no `opened_at`), con el caso aún
  abierto y sin responsable — esto último se relee de la base
  (`Validations.CaseUntouched`) porque la lista de la pantalla puede estar
  desactualizada. Quita el caso, **no** el perfil. Editar la nota quedó
  fuera: se deshace y se vuelve a capturar.
- **Bandeja "Sin asignar"**: no es una pantalla aparte; en el tablero, la
  coordinación ve en cada tarjeta sin responsable un selector "Asignar a…"
  y una casilla para asignar varias a la vez. El filtro "Sin responsable"
  ya existente es la bandeja. Los selectores usan
  `Groups.EligibleOwners` (líder + sus grupos), compartido con `CasoLive`.
- El tablero muestra el acceso "Capturar decisión" a quien está en algún
  equipo de ruta.

### Tipos de grupo elegibles para asignar (post-10b)

- **`GroupTypeSettings.follow_up_assignable?`** (default `true`): solo los
  líderes de grupos cuyo tipo lo tiene encendido pueden ser responsables de
  un caso. Se edita en `/admin/tipos/:id` ("Sus líderes pueden dar
  seguimiento"). Sigue la regla de no ramificar por nombre: es una bandera
  del tipo, no un `if` sobre "Mentoreo".
- Un líder de varios grupos cuenta si **uno** es elegible; los grupos sin
  tipo y los tipos sin ajustes guardados cuentan como elegibles. El selector
  muestra solo los grupos elegibles en la etiqueta.
- **Solo condiciona asignaciones nuevas**: quien ya es responsable conserva
  el caso aunque su tipo se deshabilite después.
- `Groups.EligibleOwners` es la única definición (selectores del tablero y
  de `CasoLive` + `Validations.OwnerAssignable`). El alta pública también
  la consulta: un único líder de un tipo no habilitado ya no se asigna como
  responsable (antes habría hecho fallar la validación y revertido el alta).
- `OrganizationSeed` deja `follow_up_assignable?: false` en Red y Zona y
  encendido en Grupo pequeño.
- Los tipos existentes quedan **habilitados** hasta que un admin los apague:
  para sacar a Mentoreo del listado hay que desmarcarlo en su tipo.

---

## 12. Caso de referencia: el reporte semanal de nuevos creyentes (2 oct 2026)

El departamento de seguimiento y control pide cada jueves, por líder y por
N.C.: fecha de profesión de fe, fuente de la papeleta (Celebración /
Tarjeta de visita / Restauración) y cinco preguntas (¿asistió a la HdC?, ¿a
la celebración?, ¿a su fiesta de bienvenida?, ¿fue visitado?, ¿primera clase
de N.C.?) más un comentario. El proceso se cierra cuando asistió a la
celebración y a su HdC, asistió a la fiesta de bienvenida, fue visitado y
completó las lecciones del Manual de Fundamentos. Una vez que empiezan las
clases, basta una actualización de la clase en que va, no un reporte cada
jueves.

**Regla de diseño:** nada de esto se cablea. Es *una* configuración posible
de lo genérico; otra iglesia combina otros criterios, fuentes y cadencias.
Ningún módulo ramifica por "HdC", "fiesta de bienvenida" ni "Manual".

### Cobertura con el diseño de 10c/10d

| Del reporte | Dónde cae | ¿Se llena solo? |
|---|---|---|
| Líder / N.C. | `owner` / `profile` del caso | Sí |
| Fecha de profesión de fe | `opened_at` ("fecha de la decisión") | Sí |
| Fecha de envío | `submitted_at` del reporte (10d) | Sí |
| ¿Asistió a la HdC? | criterio `:attendance` sobre los eventos de grupo | **Sí**: ya hay 100 asistencias de "Reunión de Grupos Pequeños" |
| ¿Asistió a la celebración? | criterio `:attendance` sobre la Celebración | **Sí**: ya hay 55 (la toma el líder de Mentoría, no el de HdC) |
| ¿Fue visitado? | criterio `:activity_count` (`:visit` ≥ 1) | Sí, con la visita registrada en el perfil |
| Fiesta de bienvenida | criterio `:manual_check` | No: lo marca un líder |
| Primera clase / lección en que va | criterio `:manual_count` (nuevo, ver abajo) | No: lo actualiza un líder |
| Cierre del proceso | los 5 criterios `required?` + aprobación de la coordinación | Sí |
| Fuente de la papeleta | catálogo de fuentes por ruta (nuevo, ver abajo) | Se elige al capturar |
| Comentario extra | `comment` del reporte | No |

Hallazgo: la mitad del reporte (HdC, celebración, visita) es información que
el sistema ya tiene; el líder solo debería confirmar lo que no puede saber
el sistema. Eso es lo que justifica el reporte pre-llenado de 10d.

### Piezas genéricas que faltaban (se suman al plan)

1. **`ClosureCriterion.kind :manual_count`** (10c): contador manual con meta
   (`params.target`), p. ej. "Lecciones del manual 3 de 8". Cumplido al
   alcanzar la meta; el progreso se actualiza sin pasar por un reporte
   semanal. Complementa a `:manual_check`.
2. **Catálogo de fuentes por ruta, `CaseSource`** (10c, pequeño): nombre
   configurable; la captura lo pide y el caso lo guarda
   (`FollowUpCase.source_id`). Convive con `source_event_id` (cuando la
   fuente es un evento concreto) y `source_note`. "Restauración" encaja: una
   persona que regresa abre un ciclo nuevo.
3. **Reporte periódico, `CaseReport`** (10d): por caso y por periodo, con el
   resumen de criterios al momento, lo que el líder confirme o añada y un
   comentario. Cadencia por ruta (`FollowUpTrack.report_weekday`, nulo = la
   ruta no pide reportes) y excepción por etapa
   (`ConsolidationStage.requires_report?`, para las etapas en que basta la
   actualización de progreso). La coordinación ve quién no reportó; el
   recordatorio reusa el digest por correo de 9d.
4. Para que las etapas reflejen este proceso (más checklist que embudo), el
   ejemplo de la ruta demo puede quedar en pocas etapas
   (Papeleta recibida → En seguimiento → En clases) con todo lo demás en
   criterios. Es solo configuración.

### Reparto actualizado

- **10c:** criterios (`attendance`, `membership`, `activity_count`,
  `time_elapsed`, `manual_check`, **`manual_count`**), checklist en
  `CasoLive`, snapshot al cerrar, catálogo de fuentes y su campo en la
  captura.
- **10d:** `CaseReport` + pantalla de reporte pre-llenado del líder, vista de
  pendientes para la coordinación, cadencia y excepción por etapa,
  recordatorio por correo, plazos, tareas plantilla y métricas.

### 10c (implementada)

- **`ClosureCriterion`** con el vocabulario cerrado de §3.3 más
  `:manual_count` (§12). `params` se castea y valida por tipo
  (`Changes.CastCriterionParams`: llegan como strings del formulario, se
  descartan claves desconocidas, los errores caen en `:params`).
- **Evaluación derivada** en `Groups.CaseCriteria` (`evaluate/1`,
  `evaluate_many/1`, `missing_required/1`, `required_progress/1`,
  `snapshot/1`): una consulta por criterio para todos los casos, nunca una
  por caso. La asistencia cuenta marcas `:present` en las reuniones del
  evento elegido (sin `event_ids`: los eventos con `defines_presence?`)
  desde la **semana** en que se abrió el caso, deduplicadas por reunión.
- **Marcas manuales** en `CaseCheck` (upsert por `(caso, criterio)`): las
  puede hacer quien trabaja el caso (dueño, coordinación, quien gestiona a
  la persona — `Checks.ActorCanWorkCase`). Se rechaza marcar criterios
  automáticos, de otra ruta o en casos cerrados. Lectura: misma regla de
  visibilidad que el caso (`ActorCanSeeCase`, con `via: :follow_up_case`).
- **`propose_closure` exige los criterios obligatorios cumplidos**
  (`Validations.RequiredCriteriaMet`, relee de la base). `close_by_exception`
  no los exige. Las rutas sin criterios no bloquean nada.
- **`closure_snapshot`** guarda ahora los criterios y su estado al cerrar;
  `CasoLive` muestra "Lo que se exigía al cerrar" desde ahí, así que
  cambiar o archivar un criterio después no reescribe la historia.
- **`CaseSource`** (catálogo por ruta) y `FollowUpCase.source_id`
  (`Validations.SourceInTrack`); `CapturaLive` muestra "Fuente" solo si la
  ruta tiene fuentes y la limpia al cambiar de ruta.
- **UI:** checklist en `CasoLive` (marcar/desmarcar, contador con
  "Guardar", botón "Proponer cierre" deshabilitado con la lista de lo que
  falta); chip "Requisitos: 1/5" en la tarjeta del tablero (solo
  obligatorios; sin chip si la ruta no tiene criterios); y en
  `/admin/consolidacion` las secciones "Fuentes" y "Requisitos de cierre"
  (formulario por tipo, obligatorio/opcional, archivar).
- **No se hizo todavía:** reordenar o renombrar criterios desde la UI
  (se archivan y recrean), ni validar en el admin que los `event_ids`
  sigan existiendo.

### Admin rediseñado (§6d, 2 oct 2026)

`AdminConsolidationStagesLive` pasó de un selector de ruta con secciones
apiladas a dos vistas en la misma URL, navegables con `handle_params/3`:

- **Listado** `/admin/consolidacion` (`?ver=todas` incluye archivadas):
  una tarjeta por ruta con etapas y casos por etapa, casos abiertos y
  tamaño del equipo; búsqueda por nombre en memoria; "Nueva ruta";
  "Restaurar" para las archivadas.
- **Detalle** `?ruta=ID&tab=etapas|requisitos|motivos|fuentes|equipo`: el
  encabezado (renombrar, interruptor "Destino del alta pública", archivar)
  es común y cada pestaña es un componente (`stages_panel`,
  `criteria_panel`, …) con su contador. `tab`/`ver` inválidos caen en
  `etapas`/`activas`.
- **Cambios de comportamiento:** el rol del equipo se edita en el sitio
  (`set_role`, `Groups.update_track_team_member!/3`); el alta de miembro
  elige por **nombre exacto** en un `<datalist>` (antes por `profile_id`);
  el tipo de requisito se elige con botones (`criterion_kind`, que cambia
  el assign y el campo oculto `kind`); los formularios de alta cambian de
  id con `form_key` para vaciarse tras guardar (los tests los buscan por
  prefijo, `form[id^=new-source-]`).
- **Sin cambios:** dominio, policies y router. Los eventos de escritura
  son los de antes.

### Seeds de la ruta (post-10c)

- **`Groups.FollowUpSeed.seed_track/2`** arma la ruta "Nuevo creyente" a
  partir del reporte semanal de referencia (§12), solo con datos: etapas
  *Papeleta recibida → En seguimiento → En clases*, fuentes (Celebración,
  Tarjeta de visita, Restauración), seis motivos de cierre con su `outcome` y
  los requisitos (celebración, grupo, fiesta de bienvenida, visita, lecciones
  del manual con meta 8; "primera clase" opcional). Lo comparten
  `OrganizationSeed` (`mix sg_admin.seed_org`) y `priv/repo/seeds.exs`.
- `OrganizationSeed` ahora también siembra el evento **Celebración** (domingo,
  reportado por el grupo pequeño) para que el requisito de celebración lea
  asistencia real; sin ese evento ese requisito se omite.
- `seeds.exs` apaga `follow_up_assignable?` en Red, Zona y Mentoría y siembra
  cuatro casos (uno sin responsable, dos en seguimiento con asistencia al
  grupo ya cumplida por el historial, uno en clases). `seeds_bare.exs` no
  cambia: solo crea la organización y el admin.
- Una base ya sembrada **no** se actualiza sola: los seeds son para bases
  nuevas. La ruta de la base de desarrollo se editó a mano para coincidir.

### 10d · reporte semanal (30 oct 2026)

Hecho: `CaseReport` y su cadencia. Lo que quedó distinto o concreto respecto
a §12:

- **Cadencia:** `FollowUpTrack.report_weekday` (1 = lunes … 7; nulo = la ruta
  no pide reportes) y `ConsolidationStage.requires_report?` (por defecto sí;
  las etapas con `false` solo piden actualización de progreso). Se configuran
  en `/admin/consolidation`, pestaña «Plazos y reportes»: día de entrega de la
  ruta y casilla «Pide reporte» por paso.
- **Periodo:** semana ISO (`period_start` = lunes). Un caso debe reporte
  **desde el día configurado** y solo la semana en curso; una semana sin
  entregar no se arrastra. Entregar otra vez la misma semana corrige
  (upsert por `(caso, periodo)`).
- **Quién entrega:** quien puede trabajar el caso (`ActorCanWorkCase`:
  responsable, coordinación de la ruta, líder que gestiona a la persona).
  Se rechaza sobre casos cerrados o rutas que no piden reportes.
- **Pantalla:** `/consolidation/reports` (`ConsolidationReportsLive`),
  enlazada desde el tablero. Muestra al responsable sus casos con el
  checklist ya evaluado (`CaseComponents.criteria_list`, compartido con
  `CaseLive`); confirma lo manual, comenta y entrega. La coordinación (y
  admin) ve además quién no ha reportado, por responsable.
- **Recordatorio:** no hay trigger nuevo. El digest diario de 9d
  (`TaskDigest`) suma los reportes pendientes del responsable y envía un
  solo correo con tareas vencidas y reportes; respeta `wants_task_email?`.
  Insiste cada día hasta que se entregue, igual que con las tareas.
- **Pendiente de 10d:** tareas plantilla por etapa y tablero de métricas.

### 10d · plazos y envejecidos (30 oct 2026)

Hecho: `FollowUpTrack.aging_days`, `ConsolidationStage.sla_days`, el módulo
`SgAdmin.FollowUp.CaseAging` y el filtro «Envejecidos» del tablero. Concreto:

- **Dos señales independientes y opcionales.** *Sin contacto*: la persona
  lleva `aging_days` días o más sin contacto humano (cualquier `Activity` que
  no sea fila de sistema: `handoff`, `stage_change`, `case_*`), contados
  desde el último contacto o, si no hay, desde que se abrió el caso. *Plazo
  del paso*: el caso lleva **más de** `sla_days` días en su etapa, contados
  desde su último `:stage_change` o desde que se abrió. Cambiar de paso
  reinicia el reloj del plazo, no el de contacto.
- **Derivado al leer**, nunca guardado, y fuera del motor de
  `AttendanceAlerts`. `CaseAging.evaluate/2` es por lote: dos consultas para
  cualquier número de casos. Comparte con el tablero la consulta de último
  contacto (`last_activity_by_profile/1`).
- **Tablero:** cada tarjeta envejecida lleva «Sin contacto hace N días»
  y/o «Pasó el plazo del paso (N días)». El filtro «Envejecidos» solo aparece
  si la ruta o algún paso tiene umbral (sin umbrales siempre estaría vacío).
- **Admin:** en la pestaña «Plazos y reportes», «Sin contacto desde hace N
  días» para la ruta y una tabla de pasos con su plazo en días; vacío o ≤ 0
  lo quita. La pestaña reúne todo lo que es regla (reporte, envejecido,
  plazos) para dejar la cabecera de la ruta con nombre, alta pública y
  archivar.
- **No se hizo:** notificar por correo los casos envejecidos (se puede sumar
  al digest como los reportes) ni contarlos en la navegación.

### Auditoría de la regla del §12 (30 oct 2026)

Revisión de que nada del código dependa de una iglesia concreta. **Lógica:**
limpia — ningún módulo ramifica por nombre de ruta, paso, motivo, evento o
fuente, y los vocabularios cerrados son de diseño (tipos de criterio,
`outcome` del motivo, rol del equipo). **Textos de interfaz** que sí asumían
una iglesia y se hicieron genéricos:

- `CaptureLive`: «Celebración» → «Evento de origen»; «Fecha de la decisión»
  → «Fecha de inicio»; «Registrar nueva decisión» → «Registrar nuevo
  seguimiento» (también en el botón del tablero).
- Plantilla de WhatsApp `invite`: quitado «este domingo», que suponía el día
  de reunión de cada grupo.
- Ayuda de «Sus líderes pueden dar seguimiento»: quitados «nuevos
  creyentes» y «Mentoreo».

**Se queda así, a propósito:** los seeds (`FollowUpSeed`, `OrganizationSeed`,
`seeds.exs`) siembran la ruta y el evento «Celebración» de la iglesia de
referencia; son plantilla, no código. Y las **plantillas de WhatsApp siguen
fijas** (`ContactLinks`): hacerlas configurables por organización es el
pendiente de ETAPA_9.md §9; la de primer contacto aún dice «nos visitaste».

### 10d · tareas por paso (30 oct 2026)

Hecho: `StageTaskTemplate` y `SgAdmin.FollowUp.StageTasks`. Una plantilla es
texto + días hasta que vence + a quién va (`:owner` o `:coordinator`), por
paso; al entrar un caso al paso se crea una `Activity :task` por plantilla,
ligada a la plantilla (`stage_task_template_id`) y al caso, sobre la persona
(sale en «Pendientes», en el perfil y en la línea de tiempo del caso).

Reglas acordadas:

1. **Sin responsable:** una plantilla `:owner` en un caso sin responsable, y
   toda plantilla `:coordinator`, van a la coordinación de la ruta: **una
   tarea por coordinador**. Sin coordinadores tampoco, no se crea nada.
2. **Sin duplicar:** al volver a entrar a un paso no se crea la tarea de una
   plantilla que ya tiene una pendiente en ese caso. Si se completó, sí se
   crea otra.
3. **Cambio de responsable:** las tareas pendientes de plantillas `:owner` se
   cancelan y se crean de nuevo para el responsable actual, con la misma
   fecha. Las de coordinación no se tocan.
4. **Cierre:** al cerrar el caso (o deshacer su captura) se cancelan sus
   tareas pendientes de plantilla. Las hechas y las creadas a mano quedan.
5. **Primer paso:** al abrir el caso se crean las tareas del paso en que
   arranca.

Además: mover un caso de paso **no** cancela las pendientes del anterior
(quien las tiene decide si siguen importando); reabrir un caso cerrado no
regenera las tareas; archivar una plantilla no toca las ya creadas.

- **Admin:** pestaña «Tareas por paso» en `/admin/consolidation`.
- **Seeds:** `FollowUpSeed` siembra el reporte de los jueves, 14 días de
  envejecimiento, 3 días de plazo para «Papeleta recibida» y cuatro tareas
  (una por paso, más una de coordinación en «En seguimiento»);
  `priv/repo/seeds.exs` añade un coordinador de ruta antes de abrir los casos.

### 10d · métricas (30 oct 2026)

Hecho: `SgAdmin.FollowUp.TrackMetrics` y `/consolidation/metrics`
(`ConsolidationMetricsLive` + `MetricsComponents`), diseñada primero como
mockup y construida tal cual. Derivado al leer, nada guardado.

**Dos vistas de la misma ruta, a propósito.** La *cohorte* son los casos
abiertos dentro del periodo (90 días, 6 meses, 1 año o todo; por defecto 90):
resumen, origen, cierres. *Ahora* son todos los casos abiertos hoy, sea cual
sea su periodo: pasos y envejecidos — un caso viejo y atascado no debe
desaparecer porque el periodo sea corto.

Definiciones:

- **Primer contacto:** días desde `opened_at` hasta la primera `Activity`
  humana sobre la persona (las filas de sistema no cuentan, igual que en
  `CaseAging`; un contacto anterior a la apertura tampoco). Corre desde la
  apertura **aunque nadie sea responsable todavía**: esa espera es lo que la
  coordinación quiere ver. Sin contacto, el caso queda fuera de la mediana y
  del «% en menos de 3 días».
- **Ciclo:** `opened_at` a `closed_at`, solo cerrados. **Cierre exitoso:**
  cerrados cuyo motivo tiene `outcome: :success`, sobre los cerrados.
  Medianas, no promedios, para que un caso rezagado no deforme la cifra.
- **Origen:** por evento de origen o por fuente (botón), con «Sin evento de
  origen» / «Sin fuente» para los que no lo traen. Es la tasa de cierre
  `:success` por celebración que pedía el criterio de aceptación.
- **Pasos:** casos abiertos, días medios en el paso, plazo si lo hay y
  cuántos envejecidos. Un paso archivado solo aparece si aún tiene casos.
  **Cierres:** por resultado y motivo; los motivos archivados se siguen
  contando.

Quién la ve: **cada quien, lo que ve en el tablero.** `TrackMetrics` lee los
casos con el actor, así que aplica la política del caso (`ActorCanSeeCase`):
la coordinación de la ruta y admin ven la ruta completa; un líder o
coordinador de red, los seguimientos de su red y los que lleva como
responsable. Con alcance parcial la pantalla lo avisa («Ves las métricas de
los seguimientos de tu red…»). Los catálogos (pasos, motivos, eventos,
fuentes) no son sensibles y se leen sin filtro. El tablero enlaza con
«Métricas» a todos. Sin `?track=`, abre la primera ruta donde el actor ve algún
caso. *(Primera versión, corregida el mismo día: la restringía a la coordinación
de la ruta, lo que dejaba sin ver sus propios números a quien coordina una red.)*

**No se hizo:** exportar, comparar periodos ni métricas por responsable o por
grupo; el avance de requisitos de cierre.

