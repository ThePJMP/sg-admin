# F1 — Tomar asistencia semanal

- **Actor:** líder (o coordinador/admin) de un grupo. Un sublíder puro no ve la acción.
- **Objetivo:** dejar registrado quién asistió a la reunión de la semana con el menor número de toques.
- **Precondiciones:** el grupo reporta un evento con seguimiento de asistencia; el actor lidera el grupo (o un ancestro).
- **Pantallas:** `/attendance` → `/groups/:id/attendance?event_id=…` (`AttendanceLive`).

## Flujo principal
1. El líder abre **Asistencia** (barra inferior) o **Tomar asistencia** (sidebar / botón en Hoy).
2. Si el líder tiene un único grupo capturable (o dirige directamente solo uno), el sistema lo lleva a su captura. Si hay varios, muestra la lista **¿De qué grupo?** y el líder toca el que corresponde.
3. Ya dentro, puede cambiar de grupo con el selector (en móvil, hoja inferior).
4. Marca **Todos presentes** (solo afecta a quienes siguen sin marcar) y corrige las excepciones tocando el estado de cada persona.
5. Al marcar a alguien ausente, en móvil se abre la hoja de **motivo de ausencia**; el motivo y una nota son opcionales.
6. Si el grupo admite visitantes, ajusta el contador de visitantes.
7. Opcionalmente escribe notas de la reunión.

## Alternativas
- **No hubo reunión** (feriado, actividad especial): botón en la cabecera. Marca el grupo como omitido; no cuenta como incumplimiento. Se puede restaurar.
- **No existe la reunión de la semana:** acción para crearla (`create_meeting_for_week`).
- **Cambiar de evento:** `pick_event`.
- **Un cambio equivocado:** volver a tocar el estado; no hay confirmación intermedia.

## Resultado
Quedan registros de asistencia por persona; alimentan Hoy (cumplimiento), Alertas y el perfil de cada persona.

## Puntos de fricción conocidos
- La lista de grupos no recuerda el último usado; un líder de red repite la elección cada semana.
- Sin tolerancia a conexión inestable (mejora #10).

## Código
`lib/sg_admin_web/live/attendance_entry_live.ex`, `attendance_live.ex`, `components/attendance_components.ex`, `lib/sg_admin/groups/tracked_events.ex`.
