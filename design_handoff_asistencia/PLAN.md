# Plan de implementación

Orden pensado para que cada etapa se pueda mergear sola y deje valor visible.
Las etapas 1–3 no tocan el esquema; las que sí lo hacen están marcadas.

---

## Etapa 1 · Captura: evento explícito y dos toques

**Archivos:** `lib/sg_admin_web/live/attendance_live.ex`,
`lib/sg_admin_web/live/helpers/group_tracked_events.ex`

1. Resolver los eventos que aplican al grupo: `Event` activos con
   `tracks_attendance?` cuyo `reporting_group_type_id` sea el tipo del grupo,
   más los de alcance de organización que lo cubran. Ya hay helper para el
   recorrido de jerarquía (`Queries.DescendantGroupsByType`).
2. Selector de evento en la cabecera del roster, alimentado por esa lista.
   Al cambiar de grupo, si el evento actual no aplica, caer al primero válido.
   La fecha y hora que se muestran vienen del `Meeting` de la semana.
3. Roster a dos botones (Presente / Ausente) sobre `set_status`. El
   `<select>` de motivo aparece solo con ausencia; elegir motivo pasa a
   `:justified`, vaciarlo vuelve a `:absent`.
4. Progreso de marcado, "Todos presentes", guardado parcial y toast.

**Aceptación:** en un grupo cuyo tipo reporta dos eventos, el selector ofrece
exactamente esos dos; cambiar de evento cambia el `Meeting` sobre el que se
marca; marcar ausente y elegir "Enfermedad" deja `status: :justified,
absence_reason: :illness`; recargar conserva lo marcado.

---

## Etapa 2 · Atribución de quién marcó · **migración**

**Archivos:** `lib/sg_admin/groups/attendance.ex` + migración

```elixir
attribute :marked_by_profile_id, :uuid_v7   # belongs_to :marked_by, Accounts.Profile
attribute :marked_at, :utc_datetime_usec
```

Se llenan en `set_status` desde el actor. `updated_at` no sirve: no dice
quién, y el caso central del diseño es el supervisor que marca por el líder que
no reportó.

**Aceptación:** una marca hecha por el líder de red sobre el grupo de un mentor
queda con el `profile_id` del líder de red y su timestamp; la interfaz muestra
la banda "Estás marcando en nombre de X".

---

## Etapa 3 · Panel acotado por evento

> **Estado: implementada** (commits `8418f60`, `03a2473`, `fe2c433`, `e26892f`).
> **Opción A:** el panel vive en `/` (`HomeLive`), no en una ruta aparte.
> `NetworkAttendancePanel.build/3` arma todo sobre `EventAttendanceReport` +
> `AttendanceAlerts`. Tokens Modernist en el tema claro de DaisyUI + shell §1
> en `Layouts.dashboard` (`:crumb`/`:active`/`:controls`). Se eliminaron
> `AttendanceReport` (promediaba mezclando eventos) y `GroupChildrenDashboardLive`.
> **Pendiente**: ítems de nav Alertas/Personas/Grupos + conmutador de rol
> (Etapas 6/7); pasada de fidelidad a los demás paneles.

**Archivos:** `lib/sg_admin_web/live/home_live.ex`,
`lib/sg_admin/groups/network_attendance_panel.ex`,
`lib/sg_admin_web/components/layouts.ex`, `assets/css/app.css`

1. Toda función de porcentaje lleva `event_id` en la firma. Un promedio que
   mezcla eventos cambia cuando el admin agrega un evento al tipo de grupo, no
   cuando la gente cambia de comportamiento — no es comparable y no debe poder
   construirse por accidente.
2. Selector de evento + periodo (6 semanas / 3 meses / 12 meses) como query
   params. La tabla lista solo grupos cuyo tipo reporta el evento elegido.
3. El cumplimiento de registro se mantiene **semanal**, con su propia
   navegación de semana, independiente del periodo.
4. Columna "Tipo" en la tabla, para que se entienda por qué un grupo aparece.

**Aceptación:** con el evento "Reunión de grupo" seleccionado, los grupos cuyo
tipo no lo reporta no aparecen (ni con 0); cambiar el periodo no altera el
bloque de cumplimiento; ningún cálculo de porcentaje se puede llamar sin
`event_id`.

---

## Etapa 4 · Evento que define presencia · **migración**

**Archivos:** `lib/sg_admin/groups/event.ex` + migración + validación

```elixir
attribute :defines_presence?, :boolean, default: false
```

Va en `Event`, no en `GroupType`: un evento de organización puede servir a
muchas redes y ya declara a qué tipo de grupo reporta. Validación nueva
(al estilo de `Validations.HasReportingSource`): a lo sumo un evento activo
con `defines_presence?` por `reporting_group_type_id` dentro de la
organización.

Uso: ordena la vista y define el promedio "principal" del grupo. **No** es el
mecanismo de las alertas — ese es el error que se corrigió en diseño: si el
evento de referencia fuera la reunión de casa, alguien que dejó de venir al
culto seis semanas no aparecería en ninguna parte.

**Aceptación:** marcar un segundo evento como `defines_presence?` para el
mismo tipo de grupo falla la validación; el detalle del grupo muestra la
etiqueta en el evento correcto.

---

## Etapa 5 · Motor de alertas · **migración**

> **Estado: motor implementado** (rama `etapa-5-motor-alertas`). Plan en
> `ETAPA_5.md`. `AttendanceAlertSettings` embebido en `Organization` (JSONB,
> acción `update_attendance_alert_settings` gated por admin). `AttendanceAlerts.for_groups/2`
> devuelve `%{alerts, no_data, settings}` con racha por evento y niveles
> `:disconnecting` / `:dropped_event`. 6 tests. **Falta:** la pantalla (Etapa
> 6, ya con mockup en el re-sync del 31 ago) y `AttendanceContact`.

**Archivos nuevos:** `lib/sg_admin/groups/attendance_alerts.ex`,
`lib/sg_admin/groups/attendance_alert_settings.ex`

Configuración por organización, con defaults:

```elixir
attribute :consecutive_absences_threshold, :integer, default: 3
attribute :justified_breaks_streak?, :boolean, default: true
attribute :window_weeks, :integer, default: 6
```

Módulo de agregación de solo lectura, siguiendo el patrón de
`MemberAttendanceReport` (no es recurso Ash). Para cada perfil, por cada
evento que le aplica:

```
racha  = ausencias consecutivas al final de la ventana
         :unmarked  -> no cuenta ni corta
         :justified -> corta si justified_breaks_streak?, si no cuenta
         :present   -> corta
base   = asistió al menos una vez a ese evento en la ventana
caidos = eventos con base y racha >= umbral
```

Clasificación:

| Nivel | Condición |
| --- | --- |
| `:disconnecting` | hay base y **todos** los eventos con base están caídos |
| `:dropped_event` | algunos caídos, al menos uno activo |
| `:no_data` | hay `:unmarked` en la ventana — se reporta aparte, nunca como ausencia |

Cada alerta devuelve la racha **por evento**, no un máximo: el motivo que se
muestra al líder ("3 semanas sin Culto dominical, 2 semanas sin Reunión de
grupo") tiene que ser verificable contra el historial.

El `alerts/1` actual de `MemberAttendanceReport` (umbral fijo de 65%) se
queda solo como indicador de tendencia en el detalle del grupo; deja de ser la
fuente de las alertas de persona.

**Aceptación:** un perfil ausente 3 semanas al culto pero presente en su
reunión de casa devuelve `:dropped_event`, no `:disconnecting`; un perfil
cuyo líder no marcó no aparece como ausente en ningún nivel; cambiar
`justified_breaks_streak?` cambia el conjunto de alertas; un perfil que nunca
asistió a un evento en la ventana no genera alerta por ese evento.

---

## Etapa 6 · Pantalla de alertas y registro de contacto · **migración**

> **Estado: implementada** (commits `1008b95`..`<contacto>`). `AttendanceContact`
> (acción `:log`, gated por `ActorManagesProfileGroups`) + migración.
> `AttendanceAlertsLive` en `/alertas`, ítem de nav. Config en vivo → persiste
> en `AttendanceAlertSettings`, solo admin. `Queries.GroupSubtree` compartido
> con `HomeLive`. Cambios de config auditados con `ash_paper_trail` en
> `Organization`. El contador "Alertas · N" del nav y el "undo" del contacto
> llegaron después (`AlertCountBadge`; `Activity` con deshacer en la sesión).

**Archivos:** `lib/sg_admin_web/live/attendance_alerts_live.ex`, `router.ex`,
recurso nuevo `AttendanceContact` (`profile_id`, `by_profile_id`,
`contacted_at`, `note`)

1. Lista ordenada por gravedad, con motivo redactado, evento, grupo y líder, y
   la acción sugerida en palabras.
2. Controles de configuración visibles (umbral, tratamiento de justificadas)
   escribiendo en `AttendanceAlertSetting`; solo editables por admin, visibles
   para todos, con recálculo en vivo.
3. "Registrar contacto" crea el `AttendanceContact` y marca la fila como
   atendida. Es lo que convierte la pantalla en herramienta y no en tablero.
4. Bloque de "sin datos" con enlace a completar registros.
5. Alcance por políticas: el líder de red ve su red completa; el líder de grupo,
   su grupo. Misma pantalla, mismas acciones — ya cubierto por
   `Checks.ActorManagesGroupRecursively`.

**Aceptación:** el líder de un grupo entra y ve solo a su gente; registrar
contacto persiste y sobrevive recarga; el conteo del menú coincide con las filas
listadas.

---

## Etapa 7 · Personas, perfil y home del líder

> **Estado: implementada.** `NetworkPeople.list/3` + `PersonasLive` en
> `/personas` (búsqueda + segmentado Todas/En riesgo/Líderes como query
> params; "En riesgo" = conjunto de `AttendanceAlerts`, no `< 65%`). Ítem de
> nav "Personas". `NetworkPeople.pulse/2` alimenta el perfil (% grande +
> barras de 6 semanas + "← Todas las personas"). El punto 3 (home por rol)
> ya lo cubre el panel de la Etapa 3: `HomeLive` se acota por `scope_groups`
> y abre con alertas + cumplimiento.

**Archivos:** `lib/sg_admin/groups/network_people.ex`,
`lib/sg_admin_web/live/personas_live.ex`, `lib/sg_admin_web/live/profile_live.ex`

1. Listado de personas con búsqueda y filtros (Todas / En riesgo / Líderes)
   como paso previo al perfil.
2. Perfil sobre `MemberAttendanceReport` + datos de `Accounts`.
3. Home del líder bifurcado por rol, abriendo con lo que hay que hacer hoy —
   alertas de su gente y registros pendientes — no con un formulario de captura.

**Aceptación:** no hay forma de llegar al perfil sin pasar por un listado o una
fila de datos; el home de un líder sin pendientes ni alertas lo dice
explícitamente en lugar de mostrar tarjetas vacías.

---

## Etapa 8 · Actividades (CRM ligero) · **migración** · *posterior al handoff*

> **Estado: en diseño.** Detalle en `ETAPA_8.md`. No sale del paquete de
> diseño — decisión de producto tras la revisión de Etapas 6/7.

Consolida `AttendanceContact` (Etapa 6) y `ProfileNote` (Etapa 7) en un
recurso `Activity` con tipo (nota/llamada/visita/mensaje/tarea), objetivo
opcional (persona **o** grupo **o** evento, tres FKs nullables), autor y
asignado, vencimiento y estado. Base para tareas asignables tipo CRM.

Antes ("En seguimiento", commit `f2575de`): `AttendanceAlerts.for_groups/2`
devuelve también `:followups` — ausencias largas con motivo registrado que
no llegan a nivel de alerta; el líder ya marca, pero su líder hacia arriba
puede no saberlo.

Reparto: **8a** núcleo + migración de datos + timeline del perfil +
alta/deshacer de contacto en Alertas. **8b** tareas asignables,
"Pendientes" en Hoy, recurrencia, actividades de grupo/evento.

---

## Etapa 9 · CRM de personas: asignación, embudo y contacto · **migración** · *posterior al handoff*

> **Estado: en diseño.** Detalle en `ETAPA_9.md`. Nace de una revisión
> competitiva (myiglesia.app, miiglesia.app) del 31 ago 2026: rescata la
> capa de consolidación y seguimiento de personas que esas plataformas
> tienen y `sg-admin` no. Asume Etapa 8a mergeada; varias piezas necesitan
> 8b.

- **9a** — responsable de seguimiento por persona
  (`Profile.follow_up_owner_id`) + embudo de etapas configurable por
  organización (`ConsolidationStage`) + tablero `/consolidacion`. `Activity`
  gana `:handoff` y `:stage_change`.
- **9b** — alta de visita sin `Profile` previo desde enlace público
  (`Group.public_signup_token`, endpoint sin actor) + "click para WhatsApp"
  con plantilla que deja `Activity{kind: :message}`. Normalización de
  teléfono a E.164.
- **9c** — consentimiento de foto/datos en `Profile` + `Household`
  (familia) en `Accounts`.
- **9d** — digest diario de tareas vencidas al `assigned_to` (`AshOban`).
- **9e** — transversal, sin esquema: `mix sg_admin.seed_org` y tarjeta
  "Primeros pasos" en `HomeLive` para admins sin grupos.

Sin nombres de `GroupType` ni de etapas hardcodeados: todo lo configurable
vive por `Organization`. Nota de seguridad para 9b (endpoint público que
crea filas) en `ETAPA_9.md` §8.

---

## Fuera de alcance de este handoff

Interfaz de administración (crear tipos de grupo, eventos, reglas de reporte).
El diseño no la ha tocado; el modelo ya la soporta.
