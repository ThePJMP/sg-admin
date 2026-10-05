# F12 — Registrar una nueva decisión en la celebración

- **Actor:** equipo del proceso (cualquier rol) y admins.
- **Objetivo:** registrar rápido, desde el teléfono, a quien tomó una decisión, sin crear duplicados.
- **Pantalla:** `/consolidation/capture` (`CaptureLive`), móvil.

## Flujo principal
1. Desde **Seguimiento de nuevos**, tocar **Registrar nueva decisión**.
2. Elegir el **proceso** y capturar nombre, teléfono, de qué celebración viene y la fecha.
3. Opcional: indicar a quién le tocaría (es solo una pista).
4. Antes de crear, el sistema muestra **coincidencias por teléfono y nombre**. Si es alguien que ya existe, usar esa ficha (`use_profile`).
5. **Registrar.** El seguimiento nace **sin responsable** y cae en "Sin asignar" para la coordinación.

## Alternativas
- **Registrados hoy:** lista de lo registrado; permite **deshacer** un registro propio durante los primeros minutos (quita el seguimiento, no el perfil).
- Si no formas parte de ningún proceso: aviso y regreso al tablero.

## Código
`lib/sg_admin_web/live/capture_live.ex`, `lib/sg_admin/follow_up/`.
