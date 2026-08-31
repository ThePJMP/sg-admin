# Etapa 1 · Captura group-first — plan de implementación

Detalle de la Etapa 1 del `PLAN.md`. Cubre la inversión de routing
(event-first → group-first), el selector de evento en la cabecera, el roster
de dos botones y "Todos presentes". No toca el esquema.

> **Estado: implementada** en la rama `etapa-1-captura-group-first`
> (2 commits). Falta: verificación visual en el navegador y decidir si el
> reason `<select>` en modo `:absent` debe mostrarse siempre o solo tras el
> primer clic (hoy: en cuanto la fila queda ausente).

---

## 1. Objetivo

Que un líder entre por **grupo** (no por evento), vea el roster con un
`<select>` de **evento** en la cabecera que ofrece solo los eventos que
aplican a ese grupo, y marque con dos toques. El evento deja de venir en la
ruta.

### Dentro de alcance

- Ruta `/groups/:id/attendance` sirve el roster directamente (hoy solo
  redirige o muestra un picker).
- `<select>` de evento en la cabecera, alimentado por
  `GroupTrackedEvents.resolve/2`.
- Roster a **dos** botones (Presente / Ausente). "Justificada" deja de ser un
  botón: se deriva de poner un motivo en una fila ausente.
- El `<select>` de motivo aparece al marcar ausente (hoy solo aparece si el
  estado ya es `:justified`).
- Botón "Todos presentes" (secundario; marca solo los pendientes — §6.2).
- Tira de últimas 6 semanas + % por miembro en el roster (README §4).
- Banda de suplencia "Estás marcando en nombre de X".
- Barra de progreso de marcado bajo la cabecera.

### Fuera de alcance

- Columna lateral "Grupos de la red" del mockup de escritorio → navegación
  del Panel (Etapa 3). El mockup móvil no la tiene; la Etapa 1 no la
  necesita (§6.4).
- Atribución real de quién marcó (`marked_by_profile_id`) → Etapa 2. La banda
  de suplencia se puede renderizar ya, pero "el registro queda con tu nombre"
  solo es cierto al cerrar la Etapa 2.
- Evento que "define presencia" como default del `<select>` → Etapa 4.
- Toast al guardar con nombre de evento/grupo/marcados → se puede hacer aquí,
  pero ver la decisión sobre guardado en §6.

---

## 2. Estado actual del código

| Ruta | Módulo | Qué hace |
| --- | --- | --- |
| `/events/:event_id/attendance` | `AttendanceLive` (1107 líneas) | La pantalla de captura real. Evento fijo por la ruta; grupo por `?viewing_group_id`; semana por `?week` |
| `/groups/:id/attendance` | `GroupAttendanceLive` (85 líneas) | Resolutor: 1 evento → `push_navigate` a `/events/...`; 0 → estado vacío; 2+ → lista-picker |

`AttendanceLive` ya resuelve bastante que **no** queremos reimplementar:

- eventos group-scoped vs organization-scoped (bootstrap de `Meeting`
  distinto — `current_week_meeting/4`, `create_week_meeting/4`);
- vista de organizador (dashboard `group_progress`) vs parte reportante
  (roster plano);
- dropdown `switchable_attendance_groups` (cambiar de grupo dentro del mismo
  evento);
- modal de adjuntar/desadjuntar grupos;
- contador de visitas por `MeetingAttendanceGroup` (ya gated por
  `@event.allow_visitors?`);
- notas de reunión, navegación de semana, estados vacíos.

`GroupTrackedEvents.resolve(group, actor)` ya devuelve
`{events, shared_event_ids}` — la lista exacta que necesita el `<select>` —
y como efecto secundario genera y adjunta el `Meeting` de la semana para los
eventos compartidos. Es lo que `GroupAttendanceLive` y `HomeLive` ya usan.

---

## 3. Decisión de arquitectura

**Un solo módulo (`AttendanceLive`), dos firmas de `mount/3`.** Se borra
`GroupAttendanceLive`; su estado vacío y su picker se absorben (el `<select>`
*es* el picker).

```elixir
# router.ex
live "/events/:event_id/attendance", AttendanceLive, :show
live "/groups/:group_id/attendance", AttendanceLive, :show   # nuevo, mismo módulo
```

```elixir
def mount(%{"event_id" => event_id}, _session, socket) do
  # entrada event-first: como hoy
  assign(socket, entry: :event, event: Groups.get_event!(event_id, ...), ...)
end

def mount(%{"group_id" => group_id}, _session, socket) do
  group = Groups.get_group!(group_id, actor: actor, load: [:parent])
  {events, shared_ids} = GroupTrackedEvents.resolve(group, actor)
  assign(socket, entry: :group, group: group, events: events, shared_event_ids: shared_ids)
end
```

`handle_params/3` converge: para cuando corre `handle_params_with_group/6` ya
están `@event` y `@group` en assigns, venga de donde venga.

### `event_id` como query param, no estado puro de LiveView

El `PLAN.md` dice "estado de la LiveView, no segmento de ruta". La
implementación concreta: **query param** `?event_id=`, no assign privado.
Razones:

- `handle_params` ya es el caballo de batalla y ya lee `?week=` así; añadir
  `?event_id=` es simétrico y no obliga a reescribir el flujo.
- El botón atrás del navegador y los enlaces profundos siguen funcionando
  ("mándame el link de la asistencia de este grupo a este evento").
- Sigue sin ser **segmento** de ruta, que es lo que el PLAN descarta.

Flujo del `<select>`: `on change` → `push_patch` a la misma ruta con el nuevo
`event_id`. Si `params["event_id"]` no está en `@events` (link viejo) → cae al
primero de la lista.

### Default del evento

`resolve/2` devuelve compartidos primero, luego propios. Para la Etapa 1, el
primero de la lista. Cuando aterrice la Etapa 4, el default preferido pasa a
ser el evento con `defines_presence?` del tipo del grupo.

### Helper de rutas

Toda ruta hoy hard-codeada como `~p"/events/#{@event.id}/attendance?..."`
(flechas de semana, `jump_to_week`, filas de `group_progress`, dropdown de
grupos) pasa por un helper que mira `@entry`:

```elixir
defp attendance_path(%{entry: :group} = a, opts),
  do: ~p"/groups/#{a.group.id}/attendance?#{Keyword.merge([event_id: a.event.id], opts)}"
defp attendance_path(%{entry: :event} = a, opts),
  do: ~p"/events/#{a.event.id}/attendance?#{maybe_viewing_group(a, opts)}"
```

---

## 4. Cambios archivo por archivo

### `lib/sg_admin_web/router.ex`
- Añadir `live "/groups/:group_id/attendance", AttendanceLive, :show`.
- Dejar la ruta `/events/:event_id/attendance` como está.

### `lib/sg_admin_web/live/group_attendance_live.ex`
- **Borrar.** Nada más lo referencia salvo el router.

### `lib/sg_admin_web/live/attendance_live.ex`

**`mount/3`** — añadir la cláusula `%{"group_id" => ...}` (arriba). La
existente de `event_id` gana `entry: :event`.

**`handle_params/3`** — cuando `@entry == :group`:
- `group` = `@group` (de la ruta, ya en assigns);
- `event` = `Enum.find(@events, & &1.id == params["event_id"])` o
  `List.first(@events)`; si `@events == []` → asignar `event: nil` y dejar que
  el render muestre el estado vacío (ver template);
- de ahí en adelante reusar `handle_params_with_group/6` tal cual.

**Cabecera del roster (template)** — cuando `@entry == :group` y
`length(@events) > 0`:
```heex
<form phx-change="pick_event">
  <select name="event_id" class="select select-sm">
    <option :for={e <- @events} value={e.id} selected={e.id == @event.id}>
      {e.title || @group.name}
    </option>
  </select>
</form>
<span class="text-sm opacity-60">{evento_cuando(@week_date, @event)}</span>
<span class="badge badge-ghost">{tipo_de_grupo_label(@group)}</span>
```
Nuevo handler:
```elixir
def handle_event("pick_event", %{"event_id" => id}, socket) do
  {:noreply, push_patch(socket, to: attendance_path(socket.assigns, event_id: id, week: ...))}
end
```

**Roster a dos botones** — quitar el botón "Justificado" (líneas ~946-954).
Dejar Presente / Ausente. El motivo promueve/degrada:
```elixir
# el <select> de motivo se muestra cuando status in [:absent, :justified]
# (hoy: solo :justified — línea 959)
def handle_event("set_absence_reason", %{"id" => id, "value" => ""}, socket),
  do: {:noreply, update_attendance(socket, id, %{status: :absent, absence_reason: nil, absence_reason_note: nil}, &Groups.set_attendance_status!/3)}

def handle_event("set_absence_reason", %{"id" => id, "value" => reason}, socket),
  do: {:noreply, update_attendance(socket, id, %{status: :justified, absence_reason: reason}, &Groups.set_attendance_status!/3)}
```
`Attendance.set_status` ya acepta `[:status, :absence_reason, :absence_reason_note]`,
así que no hay cambio de recurso.

**"Todos presentes"** — botón secundario en la cabecera:
```elixir
def handle_event("mark_all_present", _params, socket) do
  actor = socket.assigns.current_user
  for a <- socket.assigns.attendances, a.status == :unmarked do
    Groups.set_attendance_status!(a, %{status: :present}, actor: actor)
  end
  {:noreply, socket |> assign_attendances() |> put_flash(:info, "Marcados todos los pendientes como presentes. Cambia los que falten.")}
end
```
(Marca solo `:unmarked` para no pisar decisiones ya tomadas — §6.2.)

**Tira de últimas 6 + %** — cargar `MemberAttendanceReport.by_member(group,
actor)` en `assign_attendances` (o un assign nuevo) e indexar por
`profile_id` para pintar la tira y el % junto a cada fila del roster.
Cuidado: `by_member` ya hace 2 queries; llamarlo una vez por render, no por
fila.

**Banda de suplencia** — se muestra cuando el actor **no** lidera `@group`
directamente (solo vía ancestro). Ya existe la maquinaria: `led_group_ids` en
`managed_attendance_groups/3` / `filter_actor_manageable/3`. Extraer un
`leads_directly?(group, actor)` y:
```heex
<div :if={not @leads_directly?} class="...suplencia...">
  Estás marcando en nombre de <strong>{@group_leader_name}</strong>.
  El registro queda con tu nombre.
</div>
```
`@group_leader_name` = membership con `role: :leader` de `@group`.

**Barra de progreso** — `<div>` de 3px bajo la cabecera,
`width: {marcados / total * 100}%`, en acento. Los datos ya están
(`count_by_status(@attendances, :unmarked)` etc.).

**Helper `attendance_path/2`** — reemplazar `week_path/2` y los `~p"/events/..."`
literales del template (dropdown `switchable_attendance_groups` línea ~737,
filas `group_progress` línea ~877) por llamadas a él.

**Estado vacío group-first** — cuando `@entry == :group` y `@events == []`:
el mensaje que hoy vive en `GroupAttendanceLive`
("Este grupo todavía no tiene ningún evento con seguimiento de asistencia").

### Callers a auditar (enlaces a `/attendance`)

Ninguno rompe — `/groups/:id/attendance` sigue existiendo — pero conviene
revisar que apunten a la entrada correcta:

| Archivo | Línea | Nota |
| --- | --- | --- |
| `group_dashboard_live.ex` | 168 | `~p"/groups/#{@group.id}/attendance"` — correcto, ahora aterriza en el roster directo |
| `members_live.ex` | 193 | idem |
| `group_dashboard_live.ex` | 262 | `summary.attendance_path` de `GroupTrackedEvents.attendance_path/3` — hoy da `/events/...`; decidir si migrar a `/groups/...?event_id=` |
| `event_dashboard_live.ex` | 245 | `~p"/events/#{@event.id}/attendance"` — entrada event-first legítima (vienes del panel del evento), dejar |
| `home_live.ex` | 200 | `card.attendance_path` — mismo caso que group_dashboard:262 |
| `admin_catalog_live.ex` | 1171 | `/events/...` — entrada admin, dejar |

Sugerencia: `GroupTrackedEvents.attendance_path/3` pasa a emitir
`/groups/#{group.id}/attendance?event_id=#{event.id}` siempre (group-first),
y se elimina la distinción `viewing_group_id`. Los dos callers de arriba
(home, group_dashboard) quedan consistentes con el nuevo modelo sin más
cambios.

---

## 5. `GroupTrackedEvents` — ajuste menor

`attendance_path/3` hoy:
```elixir
def attendance_path(event, group, shared_event_ids) do
  if MapSet.member?(shared_event_ids, event.id),
    do: "/events/#{event.id}/attendance?viewing_group_id=#{group.id}",
    else: "/events/#{event.id}/attendance"
end
```
Pasa a:
```elixir
def attendance_path(event, group, _shared_event_ids),
  do: "/groups/#{group.id}/attendance?event_id=#{event.id}"
```
`shared_event_ids` se mantiene en la firma (o se quita y se actualizan los 3
callers) — sigue siendo útil para otras cosas del helper.

---

## 6. Decisiones tomadas

1. **Guardado inmediato (persistencia por toque).** Cada `set_status` es un
   `Ash.update` inmediato, como hoy. No hay borrador local ni guardado por
   lote. "Guardar N de M" del mockup es solo confirmación visual: toast y
   volver al panel; no cambia la persistencia.

2. **"Todos presentes" marca solo `:unmarked`.** No pisa filas ya marcadas
   (evita borrar una ausencia por doble clic). Se desvía del mockup, que pisa
   todo el roster — decisión deliberada.

3. **Sin `reported_at`. Se sigue infiriendo.** `reportó ≡ unmarked == 0`, que
   es lo que ya calcula `group_report_status/1` como `:complete`. Coincide con
   los mockups (móvil: `GP Bellavista` 4/9 marcados → "Incompleto", no cuenta
   en "6 reportaron") y con el README ("los no marcados siguen apareciendo
   como pendientes"). Con guardado inmediato no hay un momento natural al que
   colgar el flag. Centralizar el predicado en un solo lugar para poder
   ajustarlo si la iglesia pide indulgencia. Sin migración. Revisable en
   Etapa 3/5 si aparece una necesidad concreta.

4. **Sin columna lateral "Grupos de la red" en la captura.** La pantalla se
   queda a una columna, como el mockup móvil ("Fase 1"). La navegación entre
   grupos vive en el Panel (Etapa 3): la tabla de cumplimiento enlaza a la
   captura de cada grupo. El pivote "cambiar de grupo dentro del evento" ya lo
   cubre el dropdown `switchable_attendance_groups`. Mejora posterior barata:
   enlace "‹ siguiente grupo pendiente ›" en la cabecera, cuando el Panel
   defina "pendiente".

5. **El botón "Justificado" desaparece.** El roster tiene dos botones
   (Presente / Ausente). `:justified` se alcanza solo poniendo un motivo en
   una fila ausente; vaciar el motivo vuelve a `:absent`.

### Limitación conocida — "motivo que no es justificación"

El modelo colapsa "ausente + motivo" → `:justified`. No hay forma de
registrar en un gesto "ausente, sé por qué, pero no lo excuso" (se quedó
dormido, prefirió no venir). El enum `absence_reason` solo tiene categorías
excusantes y el copy del diseño es explícito ("Con un motivo la falta queda
como justificada. Sin motivo, cuenta como ausencia").

**Para Etapa 1 se mantiene binario.** El caso "sé por qué pero no lo excuso"
se registra dejando el estado en `:absent` y escribiendo el contexto en las
**notas del líder** del perfil (existen en el mockup, son para seguimiento
pastoral).

**Dónde se resolvería si el cliente confirma que es recurrente: Etapa 5**,
donde `justified_breaks_streak?` le da consecuencias reales a la distinción.
Si la iglesia configura `justified_breaks_streak?: false`, el problema
práctico casi desaparece (la justificada igual dispara alerta); el residuo es
el conteo de justificadas inflado. Si eso no basta, añadir en Etapa 5 un
valor no-excusante al enum o un booleano `excused?` separado del `reason` —
decisión de esquema que pertenece a esa etapa. **Validar con el cliente
antes de construir Etapa 5.**

---

## 7. Criterios de aceptación (ampliados)

Los del `PLAN.md` más:

- Entrar por `/groups/:id/attendance` renderiza el roster sin redirección; el
  `<select>` ofrece exactamente los eventos de
  `GroupTrackedEvents.resolve/2` para ese grupo.
- Cambiar el `<select>` hace `push_patch` con `?event_id=` y recarga el
  `Meeting` correspondiente sin remmontar.
- Un link viejo `/events/:id/attendance?viewing_group_id=X` sigue
  funcionando (entrada event-first intacta).
- Marcar ausente muestra el `<select>` de motivo; elegir "Enfermedad" deja
  `status: :justified, absence_reason: :illness`; vaciarlo vuelve a
  `status: :absent`.
- "Todos presentes" marca los pendientes y muestra toast; no navega.
- Un líder de red viendo el grupo de un mentor ve la banda "Estás marcando en
  nombre de {mentor}".
- `GroupAttendanceLive` ya no existe y ninguna ruta lo referencia.

---

## 8. Orden de PRs sugerido

1. **Routing + merge.** Ruta nueva, `mount` group-first, borrar
   `GroupAttendanceLive`, `attendance_path/2` helper, `GroupTrackedEvents`
   ajustado. El roster se renderiza igual que hoy (3 botones todavía).
   *Valor:* group-first ya funciona.
2. **Roster de dos toques.** Quitar "Justificado", promoción por motivo,
   `<select>` de motivo tras ausente, barra de progreso.
3. **Selector de evento visible + contexto.** `<select>` en cabecera,
   fecha/hora del `Meeting`, etiqueta de tipo de grupo, "Todos presentes".
4. **Enriquecer el roster.** Tira de 6 semanas + % por miembro, banda de
   suplencia.

Cada uno se mergea solo.
