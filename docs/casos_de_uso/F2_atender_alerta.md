# F2 — Atender una alerta y registrar un contacto

- **Actor:** líder o sublíder con personas a su cargo.
- **Objetivo:** saber a quién contactar, por qué, y dejar constancia mínima de que se hizo.
- **Precondiciones:** la regla de alertas está configurada (`/admin/alerts`); hay personas que cumplen alguna señal.
- **Pantallas:** Hoy (tarjeta "Personas que necesitan un contacto") → `/alerts` (`AttendanceAlertsLive`).

## Flujo principal
1. En **Hoy** el líder ve arriba la tarjeta con las primeras personas; toca **Ver todas →** (o **Alertas** en la barra inferior / sidebar).
2. En Alertas lee, por persona, la señal (`disconnecting`, `dropped_event` o `no_data`) y la acción sugerida.
3. Toca **Registrar contacto**, elige el tipo (llamada, visita o mensaje), opcionalmente escribe una nota y marca participantes.
4. Guarda. La persona pasa a "atendida" para la ventana actual y sale de la lista pendiente.

## Reglas de la alerta
- Un contacto solo silencia la alerta mientras la persona no vuelva a faltar. Si falta otra vez después, la alerta reaparece en «Contactar» y dice «Contactado el …, pero volvió a faltar. Llamar de nuevo.»
- Lunes y martes la reunión de la semana en curso (ya generada, sin marcar) no cuenta como «sin datos»; desde el miércoles sí.

## Alternativas
- **Deshacer:** solo dentro de la misma sesión de pantalla.
- **Asignar responsable de seguimiento** desde la propia fila, si otra persona debe llevar el caso.
- **Abrir el perfil** de la persona para más contexto.
- **Líder de red:** además ve grupos que llevan semanas sin registrar y recién llegados con dos faltas (según configuración).

## Resultado
Se crea una `Activity` (`call`/`visit`/`message`) visible en la línea de tiempo del perfil y en "Mis actividades".

## Puntos de fricción conocidos
- Sin contador en la navegación: no hay señal pasiva de que hay alertas (mejora #9).

## Código
`lib/sg_admin_web/live/attendance_alerts_live.ex`, `components/alerts_components.ex`, `lib/sg_admin/groups/attendance_alerts.ex`, `lib/sg_admin/follow_up/`.
