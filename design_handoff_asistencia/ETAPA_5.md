# Etapa 5 · Motor de alertas — plan

Detalle de la Etapa 5 del `PLAN.md`. La **pantalla** es la Etapa 6 y no tiene
mockup; esta etapa es solo el motor + la configuración, todo testeable sin UI.

---

## 1. Qué ya existe y por qué no basta

`EventAttendanceReport` (usado por `EventDashboardLive`) ya calcula:

- `absence_streak` — ausencias/justificadas consecutivas al final de la
  ventana, **dentro de un solo evento**;
- `cross_event_streak` — semanas de calendario consecutivas en las que faltó
  a ≥1 evento, **a nivel semana, no por evento**;
- `alerts` — `:low_attendance` (<65 %) + `:cross_event_absence` (racha ≥ 3,
  fija).

No sirve como fuente de las alertas de persona porque:

1. **No es configurable** — umbral fijo, justificada siempre cuenta como
   ausencia, ventana fija.
2. **`cross_event_streak` es a nivel semana**, no resuelve "3 semanas sin
   Culto, 2 sin Reunión de grupo" — necesitamos la racha **por evento**.
3. Opera sobre el roster de **un evento**; el motor de alertas parte de un
   **perfil** y mira todos sus eventos.

`EventAttendanceReport.alerts/1` se queda como indicador de tendencia en el
detalle del grupo (README §5). El módulo nuevo es la fuente de las alertas de
persona (README §3).

## 2. Configuración — `AttendanceAlertSettings` (migración)

Embebida en `Organization` como columna JSONB (mismo patrón que
`GroupTypeSettings` en `GroupType`), para no necesitar migración por cada
ajuste futuro. La migración solo añade la columna a `organizations`.

```elixir
attribute :consecutive_absences_threshold, :integer, default: 3   # 2 | 3 | 4
attribute :justified_breaks_streak?, :boolean, default: true
attribute :window_weeks, :integer, default: 6
```

Acción `update_attendance_alert_settings` en `Organization`, gated por
`Checks.ActorIsAdmin` (la Etapa 6 la expone; visible para todos, editable
solo por admin). Lectura: cualquiera.

## 3. Motor — `SgAdmin.Groups.AttendanceAlerts` (módulo, no recurso)

Patrón `EventAttendanceReport`: agregación de solo lectura, batch-load sin
N+1.

```
AttendanceAlerts.for_groups(group_ids, actor, opts \\ [])
```

`group_ids` = el subárbol gestionado por el actor (líder de red → toda la
red; líder de grupo → su grupo). `opts`: `:settings` (si no, se resuelve de
la organización), `:anchor` (default hoy).

### Por perfil (dedupe entre membresías)

1. **Eventos que le aplican**: unión, por cada membresía activa, de los
   eventos con seguimiento que ese grupo reporta — propios + compartidos de
   ancestro/organización (`GroupTrackedEvents` / `AncestorSharedEventByType`).
2. Por cada evento, los `status` del perfil en las reuniones de ese evento
   dentro de la ventana (`window_weeks`), viejo→nuevo.
3. `base?` = al menos un `:present` en esa ventana. ("Quien nunca fue al
   culto no dejó de ir.")
4. `racha` = ausencias consecutivas al final:
   - `:unmarked` → no cuenta ni corta
   - `:justified` → corta si `justified_breaks_streak?`, si no cuenta
   - `:present` → corta
   - `:absent` → cuenta
5. `caido?` = `base?` y `racha >= consecutive_absences_threshold`.
6. `sin_dato?` = hay algún `:unmarked` en la ventana de algún evento aplicable.

### Clasificación

| Nivel | Condición |
| --- | --- |
| `:disconnecting` | hay eventos con base y **todos** están caídos |
| `:dropped_event` | algunos caídos, al menos uno con base no caído |
| _sin alerta_ | ningún evento caído |

`:no_data` se reporta **aparte** (no es un nivel de ausencia): lista de
perfiles con `sin_dato?` y sin clasificación de ausencia, con enlace a
completar registros. Nunca se presenta como ausencia de la persona.

### Salida

```elixir
%{
  alerts: [
    %{
      profile: %Profile{},
      membership: %Membership{group: %Group{}},   # la "principal" para mostrar grupo/líder
      level: :disconnecting | :dropped_event,
      events: [%{event: %Event{}, weeks: 3}, ...],  # racha POR evento, para el motivo redactado
      action: "Llamar esta semana." | "Preguntar qué cambió; puede ser horario."
    },
    ...
  ],
  no_data: [%{profile: %Profile{}, membership: %Membership{}, events: [%Event{}, ...]}, ...],
  settings: %AttendanceAlertSettings{}
}
```

Ordenado por gravedad: `:disconnecting` antes que `:dropped_event`, y dentro
de cada uno por racha máxima desc.

## 4. Aceptación (del PLAN)

- Perfil ausente 3 semanas al culto pero presente en su reunión de casa →
  `:dropped_event`, no `:disconnecting`.
- Perfil cuyo líder no marcó → no aparece como ausente en ningún nivel (sí en
  `:no_data`).
- Cambiar `justified_breaks_streak?` → cambia el conjunto de alertas.
- Perfil que nunca asistió a un evento en la ventana → ese evento no genera
  alerta (sin `base?`).

## 5. Decisión aún abierta (no bloquea esta etapa)

"Motivo que no es justificación" (ver `ETAPA_1.md` §6). Con
`justified_breaks_streak?: false` el caso queda razonablemente cubierto (la
justificada cuenta hacia la racha). Si el cliente confirma que hace falta
distinguir "ausencia con causa conocida no excusable", es un valor extra en
el enum `absence_reason` o un `excused?` aparte — **aditivo**, no cambia la
forma del motor. Construir el motor ahora con `justified_breaks_streak?` y
revisitar.

## 6. Fuera de alcance (Etapa 6)

La pantalla, los controles de configuración en vivo, "Registrar contacto"
(`AttendanceContact`), el alcance por políticas de la LiveView. Todo eso
espera al mockup.
