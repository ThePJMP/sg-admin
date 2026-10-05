# F7 — Revisar el panel de red y el cumplimiento semanal

- **Actor:** líder de red o coordinador (un líder de célula lo ve colapsado).
- **Objetivo:** saber qué grupos reportaron, cómo va la asistencia y por qué faltan.
- **Pantalla:** `/` (`HomeLive`). En móvil, segmento **Métricas** (`?view=metrics`).

## Flujo principal
1. Abrir **Hoy**. Arriba: alertas, pendientes y actividades recientes.
2. Elegir el **evento** en el selector y el **periodo** (6 semanas, 3 meses, 12 meses).
3. En escritorio, abrir **Ver métricas de la red** (desplegado por defecto para líderes de red). Revisar KPIs, tabla de cumplimiento por semana y ranking de asistencia por grupo.
4. Cambiar de semana con las flechas de cumplimiento (no se puede pasar de la semana actual).
5. Revisar la tarjeta de **motivos de ausencia**.

## Alternativas
- Evento sin datos: "Ningún grupo de tu red reporta un evento con seguimiento de asistencia todavía."
- Sin grupos pero admin: resumen del catálogo; si no hay grupos, checklist **Primeros pasos**.
- Detalle por grupo o evento: dashboards (`/groups/:id/dashboard`, `/events/:id/dashboard`).

## Código
`lib/sg_admin_web/live/home_live.ex`, `components/home_metrics_components.ex`, `lib/sg_admin/groups/network_attendance_panel.ex`.
