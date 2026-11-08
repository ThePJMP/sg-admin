# F11 — Aprobar sugerencias de membresía

- **Actor:** líder de un ancestro del grupo (o admin).
- **Objetivo:** que quien no puede agregar directamente proponga a alguien y un líder superior lo valide.
- **Pantallas:** Hoy › **Por aprobar** (`HomeLive`) y `/groups/:id/members` (`MembersLive`).

## Flujo principal
1. Un colaborador sugiere añadir a una persona (según el modo de creación del tipo de grupo); queda **pendiente**.
2. El líder superior ve en Hoy la tarjeta **Por aprobar · N** (la más antigua primero, con los días que lleva esperando) y también la fila pendiente en la lista del grupo.
3. Toca **Aprobar** (pasa a activa) o **Rechazar**, en la propia tarjeta o en la lista.

## Reglas
- Qué tipos de grupo exigen aprobación lo decide el tipo de grupo (F16).
- Aprobar lo hace un líder de un grupo ancestro, no quien sugirió.

## Límites conocidos
- El rechazo no pide motivo ni avisa a quien sugirió.
- Un grupo sin líder en un ancestro solo lo puede aprobar un admin.

## Código
`lib/sg_admin_web/live/members_live.ex`, `lib/sg_admin/groups/membership.ex`.
