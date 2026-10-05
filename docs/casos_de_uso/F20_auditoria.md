# F20 — Consultar la auditoría

- **Actor:** administrador.
- **Pantalla:** `/admin/audit` (se puede desactivar con `config :sg_admin, admin_audit_log: false`).

## Qué muestra
Cuándo, quién y qué: la acción, el objeto y el cambio concreto (por ejemplo «define presencia: no → sí»).

## Límites
Solo lectura. Sin filtros ni paginación. No se purga desde aquí.

## Cuándo usarla
Para aclarar "¿quién cambió esto?" después de ver un porcentaje o una estructura que no cuadra.

## Código
`lib/sg_admin_web/live/admin_audit_live.ex`, `lib/sg_admin/groups/audit_log.ex`.
