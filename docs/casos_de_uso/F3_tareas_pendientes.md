# F3 — Gestionar tareas pendientes

- **Actor:** cualquier persona con perfil.
- **Objetivo:** ver qué tiene pendiente y resolverlo sin salir de Hoy.
- **Pantallas:** Hoy (tarjeta "Pendientes"); creación desde el perfil de una persona.

## Flujo principal
1. En **Hoy** la tarjeta **Pendientes** lista las tareas asignadas al usuario, o creadas por él y sin asignar. Orden: vencidas, luego por fecha, sin fecha al final.
2. **Completar** cierra la tarea. **Posponer** la mueve una semana.
3. Si no hay nada: "Sin pendientes. Estás al día."

## Crear una tarea
1. Abrir el perfil de la persona (`/profiles/:id`).
2. Elegir tipo **tarea** en el formulario de nota; escribir el texto; opcionalmente fecha límite, responsable y participantes.

## Recordatorios
Un correo diario (06:00) agrupa las tareas vencidas de cada persona. Se puede desactivar (`wants_task_email?`). Requiere el mailer real en producción.

## Código
`lib/sg_admin_web/live/home_live.ex`, `components/home_components.ex`, `lib/sg_admin_web/live/profile_live.ex`, `lib/sg_admin/accounts/profile.ex` (trigger `send_task_digest`).
