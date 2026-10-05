# F6 — Asignar responsable de seguimiento

- **Actor:** líder con alcance sobre la persona.
- **Objetivo:** que cada persona que lo necesita tenga alguien concreto pendiente de ella.
- **Pantallas:** Alertas (fila de la persona), `/profiles/:id` (bloque Datos), tablero de seguimiento de nuevos (F9).

## Flujo principal
1. En la fila de alerta, o en el perfil, abrir el selector **Responsable de seguimiento**.
2. Elegir a quién (solo opciones dentro del alcance; "Sin asignar" quita el responsable).
3. Se guarda al instante y deja una entrada **Responsable** en la línea de tiempo con el cambio.

## Reglas
- La persona elegida debe estar dentro del mismo alcance que se exige para asignar tareas.
- Solo se registra una entrada cuando el responsable realmente cambia.
- "Sin responsable" es un filtro en Gente (bajo **Más**) y en el tablero.

## Código
`lib/sg_admin/accounts/profile.ex` (`assign_follow_up_owner`), `live/profile_live.ex`, `live/attendance_alerts_live.ex`, `components/alerts_components.ex`.
