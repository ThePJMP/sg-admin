# F19 — Configurar alertas, motivos de ausencia y procesos de seguimiento

- **Actor:** administrador.

## Alertas (`/admin/alerts`)
1. Elegir cuántas **ausencias seguidas** marcan riesgo y la **ventana** que mira el motor.
2. Activar o no: **avisar de grupos en silencio** y **vigilar recién llegados**.
3. El aside muestra **en vivo** cuántas personas quedarían en riesgo hoy.
4. **Guardar**; el motor lo toma sin reiniciar.

## Motivos de ausencia (`/admin/absence-reasons`)
- Crear y **archivar** motivos. Archivar los saca de la hoja de captura; el histórico los conserva.
- Marcar si un motivo **corta la racha** de ausencias (por ejemplo, enfermedad).
- Ver **usos este mes**.

## Procesos de seguimiento (`/admin/consolidation`)
1. **Nuevo proceso**, y dentro del detalle sus pestañas: **Pasos** (ordenar, renombrar, archivar), **Qué falta para cerrar** (requisitos obligatorios), **Motivos de cierre**, **Fuentes** (de dónde llegó la persona) y **Equipo** (roles Coordinación y Registro).
2. Activar el formulario público para que las altas del enlace entren a este proceso (F13).
3. **Archivar proceso:** sale del tablero; sus seguimientos abiertos se conservan.

## Código
`lib/sg_admin_web/live/admin_alerts_config_live.ex`, `admin_absence_reasons_live.ex`, `admin_consolidation_stages_live.ex`, `components/consolidation_admin/`.
