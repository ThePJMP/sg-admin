# F5 — Consultar un perfil y dejar una nota

- **Actor:** líder que gestiona a la persona (recursivamente), la propia persona o un admin.
- **Objetivo:** ver cómo va alguien y registrar lo que se habló, sin trabajo extra.
- **Pantalla:** `/profiles/:id` (`ProfileLive`). Entradas: Gente, Alertas, tarjetas de Hoy, miembros del grupo.

## Qué muestra
- Asistencia de las últimas seis semanas, **por evento** (nunca mezclada).
- **Notas y recordatorios**: línea de tiempo con notas, llamadas, visitas, mensajes y tareas, junto con los motivos de ausencia anotados en la captura.
- **Datos**: teléfono, cumpleaños, ingreso, ocupación, domicilio, grupos, correo, responsable de seguimiento, seguimiento activo, consentimiento de foto y hogar.

## Flujo principal: dejar una nota
1. Abrir el formulario: **Agregar una nota** o **Dejar un recordatorio** (este último ya viene como tarea, con fecha y responsable).
2. Elegir tipo: **Nota**, **Llamada**, **Visita**, **Mensaje** o **Tarea**.
3. Escribir el texto. Opcionalmente indicar participantes ("Yo mismo" u otros). Para **Tarea**: fecha límite y responsable.
4. **Guardar**. Queda en la línea de tiempo (y las tareas, en Pendientes de F3).

## Alternativas
- **Editar datos** (Editar → Guardar/Cancelar): nombre, apellidos, nacimiento, ocupación, teléfono, domicilio.
- **Consentimiento de foto:** alternar.
- **Hogar:** crear ("Ej: Familia Pérez"), asignar rol (Jefe(a), Otro…) o salir del hogar.
- **Asignar responsable de seguimiento** (ver F6).

## Código
`lib/sg_admin_web/live/profile_live.ex`, `components/profile_components.ex`, `lib/sg_admin/follow_up/`, `lib/sg_admin/groups/person_attendance.ex`.
