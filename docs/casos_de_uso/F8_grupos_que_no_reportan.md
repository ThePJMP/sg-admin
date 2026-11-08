# F8 — Revisar grupos que no reportan

- **Actor:** líder de red (el aviso de silencio viene activado por defecto; el admin puede apagarlo en F19).
- **Objetivo:** detectar grupos que llevan semanas sin registrar asistencia antes de que se "enfríen".
- **Pantallas:** `/alerts` (carril de grupos en silencio) y cumplimiento en `/`.

## Flujo principal
1. Entrar a **Hoy** (arriba aparece «Sin registrar · N») o a **Alertas**.
2. Revisar el carril de **grupos en silencio** y el de **recién llegados** que ya faltaron dos veces (si están activados).
3. Contactar al líder del grupo (F2 aplica también a personas) o abrir su panel desde la tabla de cumplimiento.

## Reglas
- Un grupo con "No hubo reunión" no cuenta como incumplimiento.
- Un grupo sin líder aparece como **sin datos**, no como ausente.
- El umbral, la ventana y los dos conmutadores se configuran en F19.

## Código
`lib/sg_admin_web/live/attendance_alerts_live.ex`, `lib/sg_admin/groups/attendance_alerts.ex`, `lib/sg_admin/groups/system_health.ex`.
