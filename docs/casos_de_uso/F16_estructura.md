# F16 — Configurar la estructura: tipos de grupo, grupos, eventos y cargos

- **Actor:** administrador.
- **Objetivo:** dejar listo qué grupos existen, qué eventos miden y quién tiene qué cargo.
- **Pantallas:** `/admin/group-types`, `/admin/groups`, `/admin/events`, `/admin/titles` (y sus altas/detalles).

## Orden recomendado
1. **Tipo de grupo** (`/admin/group-types/new` → detalle): nombre y si puede ser raíz; luego reglas (quién entra, qué puede contener, modo de aprobación de miembros, nombres de roles). *Un tipo gobierna a todos sus grupos.*
2. **Evento** (`/admin/events/new` → detalle): nombre y cadencia; luego el **tipo reportador**. El aside **Alcance resultante** se recalcula en vivo; cambiarlo cambia el denominador de todos los porcentajes.
3. **Grupo** (`/admin/groups/new`): nombre, tipo y dónde vive. En el detalle: responsables (coordinador, líder, sublíder) y personas del grupo.
4. **Cargo** (`/admin/titles`): crear, **Otorgar cargo** (a una persona, en toda la organización o en un grupo) y **Revocar**.

## Cuidados
- Un grupo sin líder no puede registrar asistencia.
- Eliminar un cargo revoca todos sus otorgamientos.
- La portada `/admin` lista **Cosas que arreglar** (grupos sin líder, tipos sin eventos, duplicados, usuarios sin ficha, personas sin grupo).

## Código
`lib/sg_admin_web/live/admin_*_live.ex`, `components/admin_group_components.ex`, `lib/sg_admin/groups/system_health.ex`.
