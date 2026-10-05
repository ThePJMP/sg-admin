# Casos de uso — SG Admin

Cada flujo vive en su propio archivo con la misma plantilla (actor, precondiciones, pasos, alternativas, resultado, pantallas, dónde está en el código). Los marcados **Pendiente** aún no se han documentado.

## Líder de célula
| ID | Flujo | Estado |
|---|---|---|
| F1 | [Tomar asistencia semanal](F1_tomar_asistencia.md) | Documentado |
| F2 | [Atender una alerta y registrar un contacto](F2_atender_alerta.md) | Documentado |
| F3 | [Gestionar tareas pendientes](F3_tareas_pendientes.md) | Documentado |
| F4 | Agregar o editar miembros e invitados (`/groups/:id/members`) | Pendiente |
| F5 | Consultar un perfil y dejar una nota (`/profiles/:id`) | Pendiente |
| F6 | Asignar responsable de seguimiento | Pendiente |

## Líder de red / coordinador
| ID | Flujo | Pantalla |
|---|---|---|
| F7 | Revisar el panel de red y cumplimiento semanal | `/` |
| F8 | Revisar grupos que no reportan | `/alerts`, `/` |
| F9 | Gestionar el tablero de seguimiento de nuevos (mover, asignar, masivo) | `/consolidation` |
| F10 | Aprobar o devolver un cierre de caso | `/consolidation/cases/:id` |
| F11 | Aprobar sugerencias de membresía | `/groups/:id/members` |

## Equipo de ruta
| ID | Flujo | Pantalla |
|---|---|---|
| F12 | Capturar una decisión en la celebración | `/consolidation/capture` |

## Sin cuenta, acceso y administración
| ID | Flujo | Pantalla |
|---|---|---|
| F13 | Alta pública por enlace | `/signup/:token` |
| F14 | Registro, magic link y recuperación | `/register`, `/reset`, `/auth` |
| F15 | Onboarding de perfil | `/onboarding` |
| F16 | Estructura: tipos de grupo, grupos, eventos, títulos | `/admin/*` |
| F17 | Personas: duplicados y fusión | `/admin/people`, `/admin/people/merge/:a/:b` |
| F18 | Usuarios y permisos | `/admin/users` |
| F19 | Configurar alertas, motivos de ausencia y rutas | `/admin/alerts`, `/admin/absence-reasons`, `/admin/consolidation` |
| F20 | Auditoría | `/admin/audit` |
