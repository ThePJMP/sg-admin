# Handoff — Sugerencias UX para implementar (sg-admin)

Basado en revisión de `lib/sg_admin_web/live/{home,attendance,attendance_alerts,personas,profile,group_dashboard}_live.ex`, `design_handoff_asistencia/` y `PLAN.md` (Etapas 8–9). No toca `/admin`.

## Ahora (bajo costo, alto impacto)

### 1. ~~Selector de grupos oculto en mobile durante la captura~~ — Hecho
El `<aside id="group-switcher">` de escritorio sigue oculto bajo `md` a propósito, pero ahora hay un trigger compacto en la barra superior (`md:hidden`, `attendance_live.ex:1214`) que abre una hoja inferior dedicada para mobile (`attendance_live.ex:1715-1717`), tal como sugería la opción "bottom sheet".

### 2. ~~Bandera "no hubo reunión esta semana"~~ — Hecho
Implementado con una decisión de diseño distinta a la sugerida pero equivalente: el flag `skipped?` vive en `MeetingAttendanceGroup` (no en `Meeting`), porque una reunión puede compartirse entre grupos y "no hubo reunión" es una decisión por grupo. Acciones `:skip`/`:restore`, botón "No hubo reunión" en la cabecera de captura, y `event_attendance_report.ex`, `person_attendance.ex`, `attendance_alerts.ex`, `network_attendance_panel.ex` ya excluyen correctamente los grupos `skipped?` del cómputo de cumplimiento.

### 3. ~~Separar "mis pendientes" de las métricas de red en Home~~ — Hecho
El Panel para un líder de un solo grupo ya colapsa las métricas de red bajo un disclosure ("Ver métricas de la red"), dejando arriba solo Pendientes + CTA de asistencia — confirmado visualmente en `/` para un líder de una sola célula.

## Próximo (ya están en el plan — acelerar)

### 4. ~~Digest de recordatorios por correo (adelantar Etapa 9d)~~ — Hecho
Implementado como trigger `AshOban` sobre `Profile` (`send_task_digest`, `lib/sg_admin/accounts/profile.ex`): agrupa las `Activity{kind: :task}` `:pending` vencidas (`due_on <= today`) de cada persona, respeta `Profile.wants_task_email?` (opt-out, default `true`), y envía un email vía `SgAdmin.Accounts.Changes.SendTaskDigestEmail` / `Profile.Senders.SendTaskDigestEmail`. Corre diario a las 06:00, igual que `Event.generate_meeting`. Pendiente real: el mailer sigue en `Swoosh.Adapters.Local` (bloqueante para producción, ya conocido) y el remitente sigue siendo el placeholder `noreply@example.com`.

### 5. ~~Responsable de seguimiento por persona (adelantar Etapa 9a)~~ — Hecho
Implementado `Profile.follow_up_owner_id` (`assign_follow_up_owner`, validado por `Validations.FollowUpOwnerInScope` — mismo criterio que `Activity.assigned_to`) y `Activity{kind: :handoff}` autogenerada en cada cambio real (`Changes.LogFollowUpOwnerChange`). Selector de responsable disponible en la fila de alerta (`attendance_alerts_live.ex`, junto a "Registrar contacto") y en el bloque "Datos" del perfil (`profile_live.ex`), con el cambio visible en el timeline. `Groups.ConsolidationStage` y el tablero de consolidación completo quedan fuera de alcance, como estaba previsto.

## Después

### 6. Tolerancia a conexión inestable en captura
La captura corre sobre LiveView (conexión persistente). Evaluar un modo optimista en el cliente (JS hook que cachea el tap localmente y reintenta el `phx-click` al reconectar) para `set_status`/`pick_reason` en `attendance_live.ex`, con indicador visual de "guardando…/sin conexión".

### 7. ~~Indicador no-solo-color en matrices de asistencia~~ — Hecho
`history_dot_class/1` (`attendance_live.ex`) y ambos `cell_class/1` (`personas_live.ex`, `profile_live.ex`) ahora combinan el color de fondo con un borde de estilo/grosor distinto por estado: `presente` sin borde (línea base), `justificada` con borde punteado (`border-dashed`), `ausente` con borde sólido más grueso (`border-2`), `sin marcar` con borde de puntos (`border-dotted`) — funciona igual en los dots chicos (9px) que en la celda grande del heatmap de perfil.

### 8. ~~Unificar tokens de color de estado entre `/admin` y el shell de líder~~ — Hecho
El tema DaisyUI custom en `assets/css/app.css:62-90` ya define `--color-error`, `--color-warning`, `--color-warning-content`, etc. directamente con los hex "Modernist" (`#ec3013`, `#ffe0d9`, `#7c1405`). `badge-error`/`badge-warning` en `/admin` resuelven a los mismos valores que el shell de líder usa hardcodeados vía `bg-[#...]`. No hace falta una tabla de mapeo separada — el archivo de tema ya cumple ese rol.
