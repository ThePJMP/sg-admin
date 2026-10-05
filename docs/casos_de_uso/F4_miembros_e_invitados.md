# F4 — Agregar o editar miembros e invitados

- **Actor:** líder (o ancestro con permiso) de un grupo; admin.
- **Objetivo:** mantener la lista de personas del grupo sin duplicar fichas.
- **Pantalla:** `/groups/:id/members` (`MembersLive`). Se llega desde la captura de asistencia o el panel del grupo.

## Flujo principal: añadir una persona
1. Tocar **Añadir** (abre el modal).
2. Elegir el tipo: **miembro** o **invitado** (alguien a quien se le da seguimiento pero aún no es miembro).
3. Buscar en el catálogo de toda la iglesia (sin acentos ni mayúsculas). Seleccionar una o varias personas.
4. Si no aparece nadie, usar **Crear persona nueva** (ficha sin usuario).
5. Confirmar. Si la persona estaba en otro grupo, **se mueve** a este.

## Alternativas
- **Cambiar rol** de una persona con el selector de la fila.
- **Convertir a miembro** a un invitado (promueve; antes no cuenta en cifras oficiales).
- **Sacar** (confirmación en la propia fila: Sí/No) y **Reactivar** a alguien inactivo.
- **Aprobar / Rechazar** sugerencias pendientes cuando el tipo de grupo exige aprobación (ver F11).

## Reglas a tener presentes
- Un invitado se ve en el roster y en la captura, pero **no** cuenta en cifras oficiales.
- La pantalla muestra todo el ciclo de vida (pendientes, invitados, inactivos), no solo activos.
- Nombre, tipo y padre del grupo **no** se editan aquí: es administración (F16).

## Puntos de fricción conocidos
- Mucha información a la vez en grupos pequeños; candidata a simplificarse.

## Código
`lib/sg_admin_web/live/members_live.ex`, `components/members_components.ex`, `helpers/group_roster.ex`, `lib/sg_admin/groups/membership.ex`.
