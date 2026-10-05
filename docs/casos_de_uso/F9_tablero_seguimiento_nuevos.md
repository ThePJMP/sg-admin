# F9 — Gestionar el tablero de seguimiento de nuevos

- **Actor:** equipo del proceso (cualquier rol), coordinación y admin; el alcance lo define la política del seguimiento.
- **Objetivo:** que cada persona nueva avance paso a paso y nadie quede sin responsable.
- **Pantalla:** `/consolidation` (`ConsolidationLive`). Menú: **Seguimiento de nuevos** (en Gente: botón "Seguimiento de nuevos →").

## Flujo principal
1. Elegir el **proceso** en el selector. Las columnas son los **pasos**; las tarjetas, los seguimientos abiertos.
2. Filtrar (por ejemplo **Míos**, **Sin responsable**, **Cierre pendiente de aprobar**).
3. **Mover** una tarjeta con las flechas ‹ › al paso anterior o siguiente (deja una entrada en la línea de tiempo; no hay arrastrar).
4. **Asignar a…** un responsable desde la tarjeta.
5. Abrir la tarjeta para el detalle (F10).

## Alternativas
- **Asignación masiva** (coordinación): seleccionar varias tarjetas y **Asignar**.
- **+ persona:** crea una ficha como invitado en un grupo de la red y abre un seguimiento en el primer paso.
- **Registrar nueva decisión** (F12).
- Sin procesos: el admin los configura (F19); si no eres admin, pedirlo.

## Código
`lib/sg_admin_web/live/consolidation_live.ex`, `lib/sg_admin/follow_up/`.
