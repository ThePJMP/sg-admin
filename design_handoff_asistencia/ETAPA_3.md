# Etapa 3 · Panel acotado por evento — plan

Detalle de la Etapa 3 del `PLAN.md`. **No implementada aún.** El diseño **no
bloquea** — la barra (Evento + Periodo) y la columna Tipo ya están en el
mockup vigente; el snapshot bajo `mockups/` está desactualizado. Refrescarlo
o trabajar contra `CRM Iglesia - Escritorio v2.dc.html` vigente.

---

## 1. Estado actual

| LiveView | Qué es hoy | Acotado por evento? |
| --- | --- | --- |
| `EventDashboardLive` (`/events/:id/dashboard`, 703 líneas) | Panel **por evento** ya existente: tiles, tabla miembro×semana, sparkline, alertas | **Sí.** Vía `EventAttendanceReport.by_member(event, actor)` |
| `GroupChildrenDashboardLive` (`/groups/:id/children`) | Tabla simple: una fila por subgrupo directo, % promedio, líder, nº miembros | **No.** `descendant_average_percent` promedia todas las reuniones de todos los eventos |
| `GroupDashboardLive` (`/groups/:id/dashboard`) | Panel por grupo (miembro×semana) | Parcial — usa `MemberAttendanceReport` (mezcla eventos) |

`EventAttendanceReport` ya está bastante completo: filtra `Meeting`s por
`event_id`, y ya calcula `absence_streak`, `cross_event_streak`,
`period_delta`, `alerts`, `absence_reasons`, `coverage_percent` por semana.
**No hace falta rehacerlo** para la Etapa 3 — es la base de la Etapa 5.

`AttendanceReport.by_group/3` (group-scoped, mezcla eventos) se llama en **un
solo sitio**: `GroupChildrenDashboardLive:67`, para el resumen del propio
grupo.

## 2. El objetivo (README §2)

El "Panel de red" del README es mucho más rico que la tabla actual de
`GroupChildrenDashboardLive`:

- barra superior, en orden: **Evento** (etiqueta 11px + `<select>` nativo
  32px alto, borde `#bab6b6`, radio 7px, texto 13px/600; opciones "nombre ·
  N grupos") + **Periodo** (segmentado 3 pastillas: 6 semanas / 3 meses /
  12 meses) + **Tomar asistencia** (botón acento, derecha);
- **KPIs**: asistencia al evento en el periodo, grupos que reportaron esa
  semana, personas en alerta;
- **Cumplimiento de registro**: tabla semanal (Grupo, Líder, **Tipo** 3ª col
  en texto plano `#605d5d` sin pastilla, Promedio, Pres., Aus., Just., Sin
  marcar, acción "Ver"/"Marcar") con navegación de semana propia,
  independiente del periodo;
- **Asistencia por grupo**: ranking de barras;
- **Personas en alerta**: resumen + top 4, enlace a Alertas (Etapa 6);
- **Razones de ausencia**: barras + conteo sin motivo.

Regla central: **la tabla solo lista grupos cuyo tipo reporta el evento
elegido** — no aparecen los demás con 0.

## 3. Alcance del `<select>` de Evento

Qué eventos ofrece: los de `SupervisedEvents.resolve(group)` (eventos de
organización que algún descendiente reporta) más los propios del grupo. La
opción muestra "nombre · N grupos" donde N = subgrupos cuyo tipo reporta ese
evento. Default: el `defines_presence?` del tipo del grupo (Etapa 4); si no
hay, el primero. Query param `?scopeEventId`.

Decisión de tamaño del primer PR (no de diseño):

- **completo** — barra + KPIs + cumplimiento + ranking + razones + alertas.
  Es una reconstrucción de `GroupChildrenDashboardLive`.
- **slice** — solo barra (Evento + Periodo) + tabla de cumplimiento acotada
  por evento + columna Tipo, dejando KPIs/ranking/razones para un 2º PR.
  *Recomendado* para poder mergear antes.

## 4. Cambios de backend (sirven a cualquier opción)

1. **`AttendanceReport.by_group/3` → `by_group(groups, event_or_nil, actor,
   opts)`**: filtro `event_id` en `list_group_meetings!`, `anchor`/`weeks`
   para el periodo. Un solo caller que actualizar.
2. **`GroupChildrenDashboardLive`**: `descendant_average_percent` y
   `leaf_average_percents` reciben `event`; la fila de un subgrupo solo
   cuenta si su tipo (o el de algún descendiente) reporta el evento.
3. **KPI "grupos que reportaron"**: nuevo — cuenta subgrupos con ≥1
   `Attendance` marcada en el `Meeting` de (evento, semana). Reusar el
   predicado de "reportó" de la Etapa 1 (`unmarked == 0` para "completo",
   `> 0` para "reportó"); centralizarlo en `AttendanceThresholds` o un
   módulo nuevo.
4. **Periodo**: `6 semanas / 3 meses / 12 meses` → `weeks: 6 | 13 | 52` en
   la firma de los reportes. Query param `?rango`.
5. El bloque **Cumplimiento de registro** se queda **semanal** con su
   `?weekIdx` propio, sin mirar `?rango`.

## 5. Aceptación (del PLAN)

- Con "Reunión de grupo" seleccionado, los grupos cuyo tipo no lo reporta no
  aparecen (ni con 0).
- Cambiar el periodo no altera el bloque de cumplimiento.
- Ninguna función de porcentaje se puede llamar sin `event_id` (o `nil`
  explícito).

## 6. Recomendación

Resolver §3 primero (idealmente **(a)**: pedir el mockup de la barra). Si hay
prisa, hacer **(c)** ahora — `by_group` event-scoped + `<select>` en
`GroupChildrenDashboardLive` — y dejar el panel rico (KPIs, cumplimiento,
razones) para cuando exista el diseño. El backend del punto 4 no se
desperdicia en ningún caso.
