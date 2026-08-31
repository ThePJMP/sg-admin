# Plan de implementación

Orden pensado para que cada etapa se pueda mergear sola y deje valor visible.
Las etapas que tocan el esquema están marcadas **migración** (2, 4, 5, 6); el
resto (1, 3, 7) son solo capa web y de reporte.

---

## Etapa 1 · Captura: evento explícito y dos toques

> Plan detallado en `ETAPA_1.md` (routing, selector, roster, decisiones
> abiertas, orden de PRs).

**Archivos:** `lib/sg_admin_web/live/group_attendance_live.ex`,
`lib/sg_admin_web/live/attendance_live.ex`,
`lib/sg_admin_web/helpers/group_tracked_events.ex`

0. **Decisión de routing.** Hoy la captura es *event-first*:
   `/events/:event_id/attendance`, con el evento fijado por la URL y el grupo
   como `viewing_group_id`. El diseño es *group-first*. Opciones: (a) que
   `GroupAttendanceLive` (`/groups/:id/attendance`, que hoy solo redirige o
   muestra un picker) deje de redirigir y renderice el roster inline con el
   `<select>` de evento; (b) que `AttendanceLive` acepte montar sin
   `event_id`. Recomendado **(a)**: deja `AttendanceLive` para el enlace
   directo desde un evento y concentra el flujo nuevo en un módulo. `eventId`
   pasa a ser estado de la LiveView, no segmento de ruta.
1. Resolver los eventos que aplican al grupo: ya existe
   `SgAdminWeb.Helpers.GroupTrackedEvents.resolve/2`, que hace exactamente ese
   recorrido (vía `Queries.AncestorSharedEventByType.find_with_org_fallback/3`,
   más los eventos propios del grupo) y además genera y adjunta el `Meeting`
   de la semana. Reusarlo, no reimplementar el walk.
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

> **Estado: implementada** (rama `etapa-1-captura-group-first`). `marked_at`
> + `belongs_to :marked_by` (source `marked_by_profile_id`, `on_delete:
> nilify`) en `Attendance`; `Changes.StampAttendanceMarker` los llena en
> `set_status` y `update` desde `ActorProfile.id/1`, no-op sin perfil.

**Archivos:** `lib/sg_admin/groups/attendance.ex` + migración

```elixir
attribute :marked_by_profile_id, :uuid_v7   # belongs_to :marked_by, Accounts.Profile
attribute :marked_at, :utc_datetime_usec
```

Se llenan en `set_status` desde el actor. `updated_at` no sirve: no dice
quién, y el caso central del diseño es el supervisor que marca por el líder que
no reportó.

Nota: el actor de las LiveViews es `current_user` (un `Accounts.User`), no un
`Profile`. El change tiene que resolver el `Profile` del actor para llenar
`marked_by_profile_id`.

**Aceptación:** una marca hecha por el líder de red sobre el grupo de un mentor
queda con el `profile_id` del líder de red y su timestamp; la interfaz muestra
la banda "Estás marcando en nombre de X".

---

## Etapa 3 · Panel acotado por evento

> Plan en `ETAPA_3.md`. El selector de Evento y la columna Tipo **sí están**
> en el mockup vigente (el snapshot de `mockups/` está viejo). `EventAttendanceReport`
> ya es event-scoped; el trabajo real está en `GroupChildrenDashboardLive` y
> `AttendanceReport.by_group/3`.

**Archivos:** `lib/sg_admin_web/live/event_dashboard_live.ex`,
`lib/sg_admin/groups/attendance_report.ex`,
`lib/sg_admin/groups/event_attendance_report.ex`

1. Toda función de porcentaje lleva `event_id` en la firma. Un promedio que
   mezcla eventos cambia cuando el admin agrega un evento al tipo de grupo, no
   cuando la gente cambia de comportamiento — no es comparable y no debe poder
   construirse por accidente.
2. Selector de evento + periodo (6 semanas / 3 meses / 12 meses) como query
   params. La tabla lista solo grupos cuyo tipo reporta el evento elegido.
3. El cumplimiento de registro se mantiene **semanal**, con su propia
   navegación de semana, independiente del periodo.
4. Columna "Tipo" en la tabla (3ª, entre Líder y Promedio, texto plano
   `#605d5d`), para que se entienda por qué un grupo aparece.

**Aceptación:** con el evento "Reunión de grupo" seleccionado, los grupos cuyo
tipo no lo reporta no aparecen (ni con 0); cambiar el periodo no altera el
bloque de cumplimiento; ningún cálculo de porcentaje se puede llamar sin
`event_id`.

---

## Etapa 4 · Evento que define presencia · **migración**

> **Estado: implementada** (rama `etapa-1-captura-group-first`). `Event`
> gana `defines_presence?` (bool, default false); `Validations.SinglePresenceEvent`
> exige a lo sumo uno activo por `reporting_group_type_id` y organización
> (resolviendo la org vía `group` para eventos group-scoped), y exige que
> `defines_presence?` traiga un `reporting_group_type_id`. Etiqueta "define
> presencia" en `EventDashboardLive`, el catálogo admin y la cabecera de
> captura; toggle en el form de creación de eventos del catálogo.
> **Pendiente:** ordenar por este flag y usarlo como default del `<select>`
> de la Etapa 1 y del panel de la Etapa 3.

**Archivos:** `lib/sg_admin/groups/event.ex` + migración + validación

```elixir
attribute :defines_presence?, :boolean, default: false
```

Va en `Event`, no en `GroupType`: un evento de organización puede servir a
muchas redes y ya declara a qué tipo de grupo reporta. Validación nueva
(al estilo de `Validations.HasReportingSource`): a lo sumo un evento activo
con `defines_presence?` por `reporting_group_type_id` dentro de la
organización.

Cuidado con el alcance: para eventos de organización basta
`reporting_group_type_id` + `organization_id`; para eventos con `group_id`,
"dentro de la organización" exige resolver la organización vía el grupo. Es
más que un clon directo de `HasReportingSource`.

Uso: ordena la vista y define el promedio "principal" del grupo. **No** es el
mecanismo de las alertas — ese es el error que se corrigió en diseño: si el
evento de referencia fuera la reunión de casa, alguien que dejó de venir al
culto seis semanas no aparecería en ninguna parte.

**Aceptación:** marcar un segundo evento como `defines_presence?` para el
mismo tipo de grupo falla la validación; el detalle del grupo muestra la
etiqueta en el evento correcto.

---

## Etapa 5 · Motor de alertas · **migración**

**Archivos nuevos:** `lib/sg_admin/groups/attendance_alerts.ex`,
`lib/sg_admin/groups/attendance_alert_setting.ex`

Configuración por organización, con defaults:

```elixir
attribute :consecutive_absences_threshold, :integer, default: 3
attribute :justified_breaks_streak?, :boolean, default: true
attribute :window_weeks, :integer, default: 6
```

Módulo de agregación de solo lectura, siguiendo el patrón de
`EventAttendanceReport` (no es recurso Ash) — `MemberAttendanceReport` solo
cubre un grupo, y este motor recorre (perfil × evento) por todo el subárbol
gestionado de un líder de red. Cuidar el N+1: cargar `Meeting`/`Attendance`
de la ventana en una pasada por evento, no una por perfil. Para cada perfil,
por cada evento que le aplica:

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

**Pendiente de validar con el cliente antes de construir esta etapa:** el
modelo actual colapsa "ausente + motivo" → `:justified`, sin forma de
registrar "sé por qué faltó pero no lo excuso" (ver `ETAPA_1.md` §6). Si
resulta recurrente, aquí se decide: valor no-excusante en el enum
`absence_reason`, o booleano `excused?` separado del motivo. Con
`justified_breaks_streak?: false` el impacto práctico es menor.

**Aceptación:** un perfil ausente 3 semanas al culto pero presente en su
reunión de casa devuelve `:dropped_event`, no `:disconnecting`; un perfil
cuyo líder no marcó no aparece como ausente en ningún nivel; cambiar
`justified_breaks_streak?` cambia el conjunto de alertas; un perfil que nunca
asistió a un evento en la ventana no genera alerta por ese evento.

---

## Etapa 6 · Pantalla de alertas y registro de contacto · **migración**

> **Requiere mockup.** Esta pantalla no está dibujada (README §3 / Fidelidad).
> No construir en hifi sin una pasada de diseño previa — escritorio y móvil,
> incluyendo el bloque de configuración en vivo y el estado "atendida".

**Archivos:** `lib/sg_admin_web/live/` (LiveView nueva), `router.ex`,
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

**Archivos:** `lib/sg_admin_web/live/home_live.ex`, LiveViews de personas y
perfil

1. Listado de personas con búsqueda y filtros (Todas / En riesgo / Líderes)
   como paso previo al perfil. **Ruta nueva** — no existe índice de personas
   a nivel red; `MembersLive` es `/groups/:id/members`. La lectura se acota a
   los grupos gestionados por el actor (ya resuelto para membresías). El
   filtro **En riesgo** se calcula con el motor de alertas de la Etapa 5, no
   con el `< 65%` del mockup — mismo argumento del README §3: el porcentaje
   no es la señal de riesgo.
2. Perfil sobre `MemberAttendanceReport` + datos de `Accounts`. `ProfileLive`
   (`/profiles/:id`) ya existe; ampliarlo, no crear otra ruta.
3. Home del líder bifurcado por rol, abriendo con lo que hay que hacer hoy —
   alertas de su gente y registros pendientes — no con un formulario de captura.
   `HomeLive` ya arma tarjetas por evento (`GroupTrackedEvents` /
   `SupervisedEvents`); agregar los bloques de alertas y pendientes como
   secciones nuevas, no reemplazar las existentes.

**Aceptación:** no hay forma de llegar al perfil sin pasar por un listado o una
fila de datos; el home de un líder sin pendientes ni alertas lo dice
explícitamente en lugar de mostrar tarjetas vacías.

---

## Fuera de alcance de este handoff

Interfaz de administración (crear tipos de grupo, eventos, reglas de reporte).
El diseño no la ha tocado; el modelo ya la soporta.
