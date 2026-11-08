# F10 — Pedir, aprobar o devolver el cierre de un seguimiento

- **Actores:** quien lleva el seguimiento (responsable, quien gestiona a la persona o la coordinación) y la coordinación del proceso.
- **Objetivo:** cerrar un seguimiento con criterio, sin que quede abierto para siempre ni se cierre sin revisión.
- **Pantalla:** `/consolidation/cases/:id` (`CaseLive`).

## Flujo principal
1. Quien lleva el seguimiento revisa **Qué falta para cerrar** (casillas y contadores, por ejemplo lecciones).
2. Cuando se cumple lo obligatorio, toca **Pedir cierre**. Si falta algo, el botón está bloqueado y se indica qué.
3. El estado pasa a **Cierre pendiente de aprobar**.
4. La coordinación revisa:
   - **Aprobar cierre** (con motivo de cierre), o
   - **Devolver al responsable** (con nota).

## Reglas
- Un cierre con motivo de **éxito** exige un contacto efectivo con la persona desde que se abrió el seguimiento, o una nota que explique por qué.
- Un cierre propuesto desde un paso de salida («Resuelto») cuenta en el aviso de «cierres por aprobar» de la coordinación.
- **Reabrir** un seguimiento cerrado desde un paso de salida lo devuelve al paso inicial de la ruta.

## Alternativas
- **Cerrar sin completar** (coordinación): cierra aunque falten requisitos.
- **Reabrir** un seguimiento cerrado.
- **Cambiar de paso** o **reasignar** desde la cabecera.

## Qué queda
Línea de tiempo con cada cambio y, al cerrar, lo que se exigía en ese momento.

## Código
`lib/sg_admin_web/live/case_live.ex`, `lib/sg_admin/follow_up/` (`FollowUpCase`, máquina de estados).
