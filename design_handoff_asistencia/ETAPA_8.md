# Etapa 8 · Actividades (CRM ligero) — plan

Nace de la revisión post-Etapa 7: `AttendanceContact` (Etapa 6) resultó
demasiado pobre — un clic que registra un contacto sin nota, sin deshacer
(el `:destroy` es solo admin), y que no aparece en ninguna parte salvo un
chip gris en `/alertas` hasta que caduca la ventana. Y `ProfileNote`
(Etapa 7) es otra cosa parecida: texto libre sobre una persona, en su
propio timeline.

En vez de parchar los dos, se consolidan en un solo recurso `Activity`
que además da la base para tareas asignables con vencimiento — lo que un
CRM llama "actividades".

No tiene mockup del paquete de diseño; es una decisión de producto
posterior al handoff. Este documento es la referencia.

---

## 1. Decisiones cerradas (sesión del 1 sep 2026)

| Pregunta | Decisión |
|---|---|
| ¿A qué se ata una actividad? | Persona **o** grupo **o** evento **o** nada (suelta). No polimorfismo real: tres FKs nullables. |
| ¿Un líder asigna a un sub-líder? | Sí, y un líder de grupo superior también. Mismo patrón recursivo que ya existe (`ActorManagesProfileGroups` / `ActorManagesGroupRecursively`). |
| ¿Toca el motor de alertas? | Sí. `AttendanceContact` desaparece; su efecto (atenuar la fila mientras hay un contacto en la ventana) se generaliza a "actividad de tipo contacto reciente sobre este perfil". |
| ¿Reemplaza a `ProfileNote`? | Sí. `kind: :note`. Las notas de ausencia (`Attendance.absence_reason_note`) se quedan donde están — vienen de la captura, read-only en el timeline. |
| ¿Vencimiento y recurrencia? | Sí ambos. `due_on` + `status` desde 8a. Recurrencia en 8b: enum simple, siguiente-ocurrencia-al-completar, sin scheduler. |
| ¿Dónde vive? | Sección "Pendientes" en `HomeLive` (Hoy) + timeline por perfil + alta rápida desde Alertas. |

---

## 2. El recurso — `SgAdmin.Groups.Activity`

Dominio `Groups` (no `Accounts`): la autorización se apoya en el árbol de
grupos, que vive en `Groups`. Absorbe `ProfileNote` de `Accounts`.

```elixir
# postgres: tabla "activities"

attributes do
  uuid_primary_key :id

  attribute :kind, :atom do
    constraints one_of: [:note, :call, :visit, :message, :task]
    allow_nil? false
    public? true
  end

  attribute :body, :string, constraints: [max_length: 2000], public?: true

  # Tarea: fecha objetivo + estado. note/call/visit/message normalmente
  # nacen ya :done (son un registro de algo que pasó); :task nace :pending.
  attribute :due_on, :date, public?: true
  attribute :status, :atom do
    constraints one_of: [:pending, :done, :cancelled]
    default :done
    allow_nil? false
    public? true
  end
  attribute :completed_at, :utc_datetime_usec, public?: true

  # 8b
  attribute :recurrence, :atom do
    constraints one_of: [:none, :weekly, :biweekly, :monthly]
    default :none
  end

  timestamps()
end

relationships do
  # Objetivo — exactamente una, o ninguna (actividad suelta).
  belongs_to :profile, SgAdmin.Accounts.Profile          # nullable
  belongs_to :group, SgAdmin.Groups.Group                 # nullable
  belongs_to :event, SgAdmin.Groups.Event                 # nullable

  belongs_to :created_by, SgAdmin.Accounts.Profile        # estampado
  belongs_to :assigned_to, SgAdmin.Accounts.Profile       # nullable
end
```

Validación `Validations.SingleTarget`: a lo sumo una de
`profile_id/group_id/event_id` puesta. (Las tres null = suelta, válido.)

Referencias: `profile`/`group`/`event` con `on_delete: :delete`;
`created_by`/`assigned_to` con `:nilify`.

### Acciones

```elixir
create :log      # note/call/visit/message — status :done de una
create :add_task # kind :task, status :pending, acepta due_on, assigned_to
update :complete # status -> :done, completed_at now; si recurrence != :none, genera la siguiente (8b)
update :reopen   # :done/:cancelled -> :pending
update :cancel
destroy          # autor o admin, ver policies
```

`create` estampa `created_by` desde el actor (change
`StampActivityAuthor`, patrón de `StampContactAuthor`).

### Policies

```elixir
bypass ActorIsAdmin -> always()
read -> always()      # el alcance real lo pone el filtro del caller (subárbol)

create / update ->
  # el actor gestiona el objetivo, recursivamente:
  #   profile_id -> ActorManagesProfileGroups
  #   group_id / event_id -> ActorManagesGroupRecursively (evento: su grupo)
  #   sin objetivo -> autorizado (actividad personal del actor)
  check Checks.ActorManagesActivityTarget

# asignar: assigned_to debe ser alguien que el actor gestiona, o él mismo.
# validación en la acción, no policy.

destroy -> autor (created_by == actor profile) o admin. Nada más.
```

`ActorManagesActivityTarget` es el único módulo nuevo con lógica de
branch — un `case` de tres ramas sobre qué FK está puesta. Ese es todo
el costo del "polimorfismo".

---

## 3. Integración con el motor de alertas

`AttendanceAlerts` **no cambia su core**. La supresión sigue en la capa
LiveView (`AttendanceAlertsLive.recent_contacts/2`), que pasa a
`recent_activities/2`:

```elixir
# antes: AttendanceContact con contacted_at en la ventana
# después: Activity con kind in [:call, :visit, :message],
#          profile_id = perfil, inserted_at en la ventana
```

Para el carril **"En seguimiento"** (`:followups`, commit `f2575de`): una
actividad de contacto reciente lo **pospone** — no lo borra — N semanas.
Decidir N en 8b (propuesta: 3). En 8a basta con que "En seguimiento"
también ofrezca el alta rápida de actividad.

---

## 4. UI

### 4a. Timeline del perfil (`ProfileLive`)

`assign_notes/1` ya interleava `ProfileNote` + notas de ausencia. Pasa a
`Activity` (todas las de ese `profile_id`) + notas de ausencia. Cada fila:
icono por `kind`, cuerpo, autor, fecha; las `:task` muestran estado y
`due_on`. El input "Agregar nota" gana un selector de tipo.

### 4b. "Pendientes" en Hoy (`HomeLive`) — 8b

Sección nueva: actividades con `status: :pending` **asignadas a mí** (o
creadas por mí sin asignar), ordenadas por `due_on` (vencidas primero).
Acciones inline: completar, posponer.

### 4c. Alertas (`AttendanceAlertsLive`)

"Registrar contacto" → "Registrar actividad": despliega tipo
(llamada/visita/mensaje) + nota corta opcional + guardar. Deshacer
disponible en la misma sesión (la fila recién creada). El chip resultante
muestra la nota.

### 4d. Grupo / evento — 8b

`GroupDashboardLive` / `EventDashboardLive` ganan su propia lista de
actividades (`group_id` / `event_id`).

---

## 5. Migración de datos

```
profile_notes      -> activities (kind: :note, status: :done,
                       profile_id, body, created_by = author_profile,
                       inserted_at preservado)
attendance_contacts -> activities (kind: :call, status: :done,
                       profile_id, body = note, created_by = by_profile,
                       inserted_at = contacted_at)
```

Luego se borran los recursos `ProfileNote` y `AttendanceContact`, sus
tablas, las definiciones de dominio (`add_profile_note`,
`log_attendance_contact`, `list_attendance_contacts`) y los tests que los
cubren se reescriben contra `Activity`.

`ash_paper_trail` en `Organization` no se toca. Considerar paper_trail en
`Activity` (historial de estado de tareas) — probablemente 8b.

---

## 6. Reparto en dos etapas

### Etapa 8a — núcleo + consolidación

Refactor de bajo riesgo que salda la deuda de Etapas 6/7.

- `Activity` con FKs nullables, `kind`, `body`, `due_on`, `status`,
  `completed_at`, `created_by`, `assigned_to`. **Sin** `recurrence` aún.
- `SingleTarget`, `ActorManagesActivityTarget`, `StampActivityAuthor`.
- Migración `profile_notes` + `attendance_contacts` → `activities`.
- `ProfileLive` timeline lee `Activity`.
- `AttendanceAlertsLive`: alta de actividad + nota + deshacer en sesión;
  `recent_activities/2` reemplaza `recent_contacts/2`.
- Borrar `ProfileNote`, `AttendanceContact` y sus tablas/tests.

**Aceptación:** el timeline del perfil muestra las notas y contactos
migrados sin pérdida; registrar un contacto desde Alertas pide (opcional)
una nota y se puede deshacer en la misma sesión; un líder no-admin puede
borrar una actividad que él creó.

### Etapa 8b — superficie CRM

- `add_task` / `complete` / `reopen` / `cancel`, `due_on` editable,
  `assigned_to` con validación de alcance.
- Sección "Pendientes" en `HomeLive`.
- `recurrence` + generar-siguiente-al-completar.
- Actividades en `GroupDashboardLive` / `EventDashboardLive`.
- Posponer el carril "En seguimiento" al registrar una actividad de
  contacto (definir la ventana).

**Aceptación:** un líder de red crea una tarea "visitar" asignada a un
sub-líder con vencimiento; al sub-líder le aparece en Hoy; al completar
una tarea semanal recurrente se crea la siguiente a 7 días.

---

## 7. Abierto para 8b

- Ventana de posposición del followup tras una actividad de contacto (¿3
  semanas?).
- ¿`:task` sin objetivo (suelta) aparece en Hoy solo para su `created_by`?
  Sí, propuesta.
- Notificaciones de vencimiento — fuera de alcance de 8b salvo que se
  pida; `ash_oban` está disponible.
- ¿Fusionar el input de captura de `absence_reason_note` con actividades?
  No — se queda en la captura.
