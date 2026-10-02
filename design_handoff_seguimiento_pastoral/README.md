# Handoff: participantes múltiples en `Activity` + hoja de ruta de seguimiento pastoral

Basado en revisión de `sg-admin` (main @062e337e) — `lib/sg_admin/groups/activity.ex`,
`design_handoff_asistencia/ETAPA_9.md`, `handoff_ux_sugerencias.md`. No son mockups HTML:
es una especificación para implementar directamente en el código Ash existente, siguiendo
el mismo formato que `ETAPA_8.md`/`ETAPA_9.md` del propio repo.

## Parte 1 — Actividades con múltiples participantes

### Problema
`Activity` (`lib/sg_admin/groups/activity.ex`) tiene `created_by_id` y `assigned_to_id`,
ambos singulares. No hay forma de registrar que una visita, llamada o tarea la hicieron
dos personas juntas (p. ej. líder + sublíder visitando a una familia).

### Esquema propuesto

Nueva tabla `activity_participants`, join `Activity` ↔ `Profile`:

```elixir
# nuevo recurso: SgAdmin.Groups.ActivityParticipant (tabla "activity_participants")
belongs_to :activity, Activity, allow_nil?: false
belongs_to :profile, SgAdmin.Accounts.Profile, allow_nil?: false
identity :unique_activity_profile, [:activity_id, :profile_id]
```

`created_by_id` se mantiene sin cambios (quién *registró* la actividad en el sistema —
autoría/auditoría). `activity_participants` es "quién estuvo" — puede incluir al autor o
no (alguien puede registrar una visita que hizo otra persona).

Migración: al desplegar, backfill de cada `Activity` existente creando una fila
`activity_participants` con `profile_id = created_by_id`, para no perder historial.

### Acciones

- `Activity.log` y `Activity.add_task` ganan un argumento `participant_ids: {:array, :uuid}`
  (no acepta directo, se procesa en un `change` propio tras el create).
- Nuevo `change SgAdmin.Groups.Changes.AttachActivityParticipants` — crea las filas del
  join a partir del argumento; si viene vacío, default a `[actor_profile_id]`.
- `update :add_participant` / `:remove_participant` para editar después de creada
  (p. ej. "se me olvidó agregar a Luis").

### Autorización

Sin check nuevo. La política de `create`/`update` sobre `Activity` no cambia
(`ActorManagesActivityTarget`, basada en el *target*, no en los participantes). Se agrega
una validación de alcance sobre `participant_ids` — mismo patrón que
`Validations.AssignedToInScope` para `assigned_to_id`: cada `profile_id` debe ser el propio
actor o alguien que el actor gestiona.

### UI

- Formulario "Registrar contacto" (`AttendanceAlertsLive`, `ProfileLive`) gana un selector
  multi-persona "¿quién participó?", precargado con el actor.
- Timeline de `ProfileLive`: la fila de actividad muestra todos los participantes
  ("Visita · Ana y Luis") en vez de solo el autor.
- `PersonasLive` / reportes de actividad por líder: si se filtra "actividades de Ana",
  debe incluir las que Ana participó aunque no las haya creado ella.

### Criterio de aceptación

Un líder registra una visita y agrega a su sublíder como participante; la actividad
aparece en el timeline de la persona visitada mostrando a ambos; el sublíder también la
ve al filtrar "mis actividades" aunque no la haya creado él.

---

## Parte 2 — Hoja de ruta de seguimiento pastoral

El propio equipo ya diagnosticó y priorizó estas brechas en `ETAPA_9.md`; esto es una
recomendación de secuencia, no una especificación nueva.

| # | Brecha | Estado | Prioridad sugerida | Por qué |
|---|---|---|---|---|
| 1 | Tablero de consolidación (Kanban por etapas) | Diseñado (9a), no construido | Alta | El dato ya existe (`follow_up_owner_id` implementado); falta solo la vista. Es la pieza que más visibilidad pastoral da de un vistazo. |
| 2 | Botón WhatsApp con plantilla | Diseñado (9b) | Media | Requiere `NormalizePhone` + helper; bajo riesgo técnico, alto uso diario esperado. |
| 3 | Alta pública de visitas (`/registro/:token`) | Diseñado (9b) | Media | Depende de mitigaciones de seguridad (rate-limit, honeypot) antes de mergear — revisar `ETAPA_9.md` §8. |
| 4 | Consentimiento de foto/datos + hogar (familias) | Diseñado (9c) | Baja | No bloquea seguimiento diario; hacerlo cuando haya cupo. |
| 5 | Recordatorios por correo | **Hecho** | — | Confirmar remitente real antes de producción (ver bloqueadores). |
| 6 | Semilla "primeros pasos" para nueva iglesia | Diseñado (9e) | Baja, salvo que haya onboarding de nuevas iglesias pronto | |

## Bloqueadores de producción (recordatorio, ya documentados en el repo)

- Mailer en `Swoosh.Adapters.Local` — magic link y digest de tareas no salen de verdad.
  Configurar un adapter real (Mailgun/SES/Postmark) antes de salir a producción.
- Remitente placeholder `noreply@example.com` — cambiar por un dominio verificado.
- Varias pantallas asumen una sola `Organization` (`list_organizations!() |> hd`) —
  aceptable para una sola iglesia; revisar si se planea multi-tenant.

## Archivos relevantes

- `lib/sg_admin/groups/activity.ex` — recurso a extender
- `lib/sg_admin/groups/checks/actor_manages_activity_target.ex` — política sin cambios
- `lib/sg_admin/groups/validations/assigned_to_in_scope.ex` — patrón a replicar para participantes
- `design_handoff_asistencia/ETAPA_9.md` — especificación completa de la Parte 2
- `handoff_ux_sugerencias.md` — estado real de qué de la Etapa 9 ya está hecho
