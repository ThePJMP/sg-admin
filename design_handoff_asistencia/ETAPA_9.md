# Etapa 9 · CRM de personas: asignación, embudo y contacto — plan

Nace de una revisión competitiva (myiglesia.app, miiglesia.app) hecha el
31 ago 2026. Las dos plataformas cubren finanzas, cursos y campañas que
quedan fuera de alcance; lo que sí vale la pena traer es la **capa de
consolidación y seguimiento de personas**, donde tienen patrones que
`sg-admin` no modela todavía.

No tiene mockup del paquete de diseño; es una decisión de producto
posterior al handoff, igual que la Etapa 8. Se apoya en `Activity`
(Etapa 8) — **Etapa 9 asume 8a mergeada** y varias piezas necesitan 8b.

Sin mezclar con nombres de `GroupType` ni de etapas hardcodeados: todo lo
configurable vive por `Organization` (ver
`memory/feedback_no_hardcoded_group_type_names.md`).

---

## 1. Qué se rescata y de dónde

| # | Patrón | Fuente | Sub-etapa |
|---|---|---|---|
| 1 | Responsable de seguimiento **por persona** (un dueño entre tareas) | myiglesia: "consolidador asignado" | 9a |
| 2 | Embudo de consolidación con **etapas configurables** | miiglesia: pipeline visual | 9a |
| 3 | Alta de visita sin `Profile` previo, desde un enlace público | myiglesia: "public join link" | 9b |
| 4 | "Click para WhatsApp" con plantilla, desde seguimiento | miiglesia: integración WhatsApp | 9b |
| 5 | Consentimiento de foto / datos | myiglesia: consent tracking | 9c |
| 6 | Familia / hogar | myiglesia: family hierarchies | 9c |
| 7 | Recordatorio de vencimiento de tareas (digest) | miiglesia: recordatorios automáticos | 9d |
| — | Semilla de arranque / "primeros pasos" | ambas: setup en 5 min | 9e (transversal) |

---

## 2. Decisiones a cerrar

Propuestas del análisis; confirmar antes de implementar.

| Pregunta | Propuesta |
|---|---|
| ¿Responsable como atributo o recurso con historial? | Atributo `Profile.follow_up_owner_id` + `Activity{kind: :handoff}` autogenerada al cambiar. Sin recurso aparte. |
| ¿Quién asigna responsable? | Quien gestiona los grupos de la persona (`ActorManagesProfileGroups`), a alguien que gestiona **o a sí mismo**. Mismo criterio que `Activity.assigned_to` en 8b. |
| ¿La etapa de consolidación toca el motor de alertas? | No. El core de `AttendanceAlerts` no cambia (misma disciplina que Etapa 8). La etapa solo se **muestra** en la fila de alerta y filtra vistas. |
| ¿`Profile` sin etapa = ? | `consolidation_stage_id` nil = fuera del embudo (miembro establecido o nunca entró). El embudo es opt-in por persona. |
| ¿El enlace público crea `Membership`? | Crea `Profile` (vía `create_roster_member`, que ya existe) + lo pone en la primera etapa activa. **No** crea `Membership`: eso lo decide un líder al asignarlo a una célula. |
| ¿Identificador del enlace público? | Token por `Group` (`public_signup_token`, generado a demanda, revocable). Nada a nivel organización todavía. |
| ¿Plantillas de WhatsApp configurables? | 9b arranca con 2–3 plantillas fijas en español con interpolación (`{nombre}`, `{lider}`). Configurables por `Organization` = abierto. |
| ¿`Activity` puede apuntar a un `Household`? | No en 9c. "Visitar a la familia" se registra sobre un `Profile` de la familia con el vínculo visible en el timeline. Reevaluar si molesta. |
| ¿Recordatorios: a quién? | Al `assigned_to` de tareas `:pending` vencidas, un solo email-digest diario. Opt-out con `Profile.wants_task_email?` (default true). |

---

## 3. Cambios de esquema

Todas las sub-etapas tocan esquema. Migraciones separadas por sub-etapa.

### 9a — asignación + embudo

```elixir
# profiles  (Accounts.Profile)
attribute :follow_up_owner_id, :uuid_v7          # belongs_to :follow_up_owner, Profile, nilify on delete
attribute :consolidation_stage_id, :uuid_v7      # belongs_to :consolidation_stage, nilify on delete

# nuevo recurso: SgAdmin.Groups.ConsolidationStage   (tabla "consolidation_stages")
attribute :name, :string, allow_nil?: false
attribute :position, :integer, allow_nil?: false      # orden en el tablero
attribute :active?, :boolean, default: true
belongs_to :organization, Organization, allow_nil?: false
identity :unique_stage_name, [:organization_id, :name]
identity :unique_stage_position, [:organization_id, :position]
```

Vive en `Groups` (no `Accounts`): la autorización se apoya en el árbol de
grupos. `ConsolidationStage` es admin-only para create/update/destroy,
`read` abierto — mismo patrón que `GroupType` / `Title`.

`Activity.kind` gana dos valores (Etapa 8 §2): `:handoff` (cambió el
responsable) y `:stage_change` (avanzó/retrocedió en el embudo). Ambas
nacen `status: :done`, se autogeneran, cuerpo redactado
("De consolidación → Asignada a célula", "Responsable: — → Ana").

### 9b — enlace público + teléfono normalizado

```elixir
# groups
attribute :public_signup_token, :string           # nil = sin enlace activo; base64url 16 bytes
identity :unique_signup_token, [:public_signup_token]   # where token is not null

# organizations
attribute :default_country_code, :string, default: "+52"   # para normalizar teléfonos del alta pública
```

Acción `Group.rotate_signup_token` / `clear_signup_token` (admin o líder
del grupo). Nada de PII en el token.

Normalización de `Profile.phone` a E.164 con `default_country_code` como
prefijo cuando el número viene local — `Changes.NormalizePhone`, aplicada
en `create_roster_member`, `create`, `update`. Necesario para que
`wa.me/<phone>` funcione (#4).

### 9c — consentimiento + hogar

```elixir
# profiles
attribute :photo_consent, :boolean, default: false
attribute :photo_consent_at, :utc_datetime_usec
attribute :household_id, :uuid_v7                  # belongs_to :household, nilify on delete
attribute :household_role, :atom                   # one_of [:head, :spouse, :child, :other], nullable

# nuevo recurso: SgAdmin.Accounts.Household         (tabla "households")
attribute :name, :string, allow_nil?: false        # "Familia May"
belongs_to :organization, Organization, allow_nil?: false
has_many :members, Profile
```

`Household` en `Accounts` (dato puramente de personas, sin árbol de
grupos). Visible/editable por quien puede editar cualquiera de sus
miembros (`ActorManagesProfileGroups` sobre cualquier `member`), y admin.

### 9d — preferencia de correo

```elixir
# profiles
attribute :wants_task_email?, :boolean, default: true
```

---

## 4. Autorización

Sin checks nuevos salvo uno. Reusa:

- **Asignar responsable / mover de etapa**: `update` en `Profile` ya está
  gated por `relates_to_actor_via(:user)` **o**
  `ActorManagesProfileGroups`. Las dos acciones nuevas
  (`assign_follow_up_owner`, `set_consolidation_stage`) caen en la misma
  policy. La validación de que `follow_up_owner_id` sea alguien que el
  actor gestiona (o él mismo) va **en la acción**, no en policy — patrón
  de `Activity.assigned_to` (Etapa 8 §Policies).
- **`ConsolidationStage` CRUD**: `bypass ActorIsAdmin`, resto deniega.
- **`Household` CRUD**: check nuevo `ActorManagesHouseholdMembers` —
  `true` si el actor gestiona los grupos de algún `Profile` del hogar
  (envuelve `ActorManagesProfileGroups` en un `exists`). Único módulo con
  lógica nueva.
- **Enlace público** (`/registro/:token`): endpoint **sin actor**. La
  acción `Profile.create_roster_member` hoy exige `actor_present()`;
  se añade `create_public_signup` con policy `authorize_if always()` pero
  con superficie mínima — solo `first_name`, `paternal_last_name`,
  `phone`, más el `group_id` **derivado del token en el server**, nunca
  del form. Sin `admin`, sin `user_id`, sin rol. Honeypot + throttle por
  IP en el controller. Ver §7 nota de seguridad.

---

## 5. UI

### 5a. Tablero de consolidación — `ConsolidacionLive` (`/consolidacion`) · 9a

- Columnas = `ConsolidationStage` activas por `position`; tarjetas =
  `Profile` con `consolidation_stage_id` en esa etapa, **acotadas al
  subárbol del actor** (`Queries.GroupSubtree` + `ActorManagesProfileGroups`,
  ya compartido con `HomeLive`/`AttendanceAlertsLive`).
- Tarjeta: nombre, responsable (avatar/iniciales), última actividad,
  botón "avanzar" / "retroceder" (drag opcional, no en 9a).
- Filtro "sin responsable" y "míos" (responsable = actor).
- Alta rápida: "+ persona" crea `Profile` roster-only ya en la primera
  etapa, sin salir del tablero.

### 5b. Ítem de nav + segmentos en Personas · 9a

- `PersonasLive` (`/personas`, Etapa 7): nuevo segmento "Sin responsable"
  y "En consolidación"; columna con la etapa actual.
- `NetworkPeople.list/3` gana esos filtros.

### 5c. Perfil — `ProfileLive` · 9a/9c

- Bloque "Seguimiento": responsable actual (editable inline por quien
  puede), etapa de consolidación (selector), botones de contacto (#4).
- Badge de consentimiento de foto (9c) y bloque "Hogar" con los miembros
  y navegación entre ellos (9c).
- El timeline ya interleava `Activity` (Etapa 8 §4a); `:handoff` y
  `:stage_change` aparecen como filas de sistema.

### 5d. WhatsApp · 9b

- Helper `SgAdminWeb.ContactLinks.whatsapp(phone, template, assigns)` →
  `https://wa.me/<e164>?text=<plantilla interpolada>`.
- Botón en: filas de `AttendanceAlertsLive`, tarjetas de
  `ConsolidacionLive`, bloque "Seguimiento" de `ProfileLive`.
- Hook JS: al abrir el enlace, `pushEvent("log_contact", …)` crea
  `Activity{kind: :message, body: "WhatsApp · <plantilla>"}` sobre el
  perfil → alimenta la supresión de alertas de Etapa 8 §3.

### 5e. Alta pública — `PublicSignupController` + `SignupLive` · 9b

- Ruta fuera del pipeline autenticado: `GET/POST /registro/:token`.
- Form: nombre, apellido, teléfono, "¿cómo nos conociste?" (texto libre,
  a `Activity{kind: :note}`), checkbox de consentimiento de foto/datos.
- Éxito: página de gracias, sin login. El `Profile` queda en la primera
  etapa, con `follow_up_owner` = líder del grupo del token (o nil si no
  hay uno claro → cae en "sin responsable" del tablero).

### 5f. Recordatorios · 9d

- Worker `AshOban` diario (scheduled action en `Activity` o worker plano):
  agrupa tareas `:pending` con `due_on <= today` por `assigned_to` con
  `wants_task_email?`, un email por persona con la lista y enlaces al
  perfil / a "Pendientes" (Etapa 8b §4b). Swoosh + `SgAdmin.Mailer`.

### 5g. Primeros pasos · 9e

- `mix sg_admin.seed_org "Nombre Iglesia"`: crea `Organization`, un set
  razonable de `GroupType` con reglas de nesting y `settings`,
  `AttendanceAlertSettings` por defecto, 4–5 `ConsolidationStage`, un
  `Event` de ejemplo con `defines_presence?`. Reutilizable por
  dev/seeds/tests.
- `HomeLive`: para un admin cuya organización tiene 0 grupos, una tarjeta
  "Primeros pasos" con checklist (crear tipos, crear grupos, crear
  evento, invitar líderes) en vez del panel vacío.

---

## 6. Integración con `Activity` y el motor de alertas

- `AttendanceAlerts` **no cambia su core**. La fila de alerta gana, en la
  capa LiveView, la etapa de consolidación y el responsable, para que el
  líder de red vea "en alerta y sin responsable" de un vistazo.
- El carril "En seguimiento" (`:followups`, Etapa 8) y la supresión por
  contacto reciente ya operan sobre `Activity`; los `:message` de
  WhatsApp (#4) entran ahí sin trabajo extra.
- `:handoff` / `:stage_change` son `Activity` como cualquier otra: no
  suprimen alertas (no son contacto con la persona), solo historial.

---

## 7. Reparto en sub-etapas

Cada una se mergea sola y deja valor visible.

### 9a · Responsable + embudo · **migración**
`ConsolidationStage` (+ admin CRUD `/admin/consolidation-stages/:org`),
`Profile.follow_up_owner_id` / `consolidation_stage_id` + acciones y
validación de alcance, `Activity` kinds `:handoff` / `:stage_change`,
`ConsolidacionLive`, segmentos en `PersonasLive`, bloque "Seguimiento" en
`ProfileLive`.
**Aceptación:** un líder de red asigna a Ana como responsable de una
persona de su red y la mueve de etapa; ambos cambios aparecen en el
timeline; el tablero solo muestra personas del subárbol del actor; asignar
como responsable a alguien fuera de su gestión falla la validación.

### 9b · Alta pública + WhatsApp · **migración**
`Group.public_signup_token` + rotación, `Organization.default_country_code`,
`Changes.NormalizePhone`, `Profile.create_public_signup`,
`PublicSignupController` + `SignupLive`, helper y botones de WhatsApp con
log de `Activity`.
**Aceptación:** con un token válido, un desconocido se registra sin login y
aparece en la primera etapa del tablero con el líder del grupo como
responsable; rotar el token invalida el enlace anterior; el botón de
WhatsApp abre el chat con el texto de la plantilla y deja un `:message` en
el timeline que pospone la alerta.

### 9c · Consentimiento + hogar · **migración**
`Profile.photo_consent` / `photo_consent_at` / `household_id` /
`household_role`, `Household` + `ActorManagesHouseholdMembers`, edición en
`ProfileLive` y en el alta pública, bloque "Hogar".
**Aceptación:** marcar consentimiento estampa la fecha; el perfil muestra
los miembros del hogar y se navega entre ellos; quien gestiona a un
miembro puede editar el hogar, quien no, no.

### 9d · Recordatorios · **migración menor**
`Profile.wants_task_email?`, worker `AshOban` diario, plantilla de correo.
**Aceptación:** una tarea `:pending` vencida asignada a un sub-líder le
llega en el digest del día siguiente; con `wants_task_email?: false` no
llega; una tarea sin vencer no aparece.

### 9e · Primeros pasos · transversal (sin esquema)
`mix sg_admin.seed_org`, tarjeta "Primeros pasos" en `HomeLive`.
**Aceptación:** `mix sg_admin.seed_org "Prueba"` deja una organización
usable de punta a punta; un admin sin grupos ve la checklist en vez de un
panel vacío.

---

## 8. Nota de seguridad — alta pública (9b)

Endpoint sin autenticación que **crea filas**. Mitigaciones mínimas antes
de mergear 9b:

- El `group_id` sale del token en el server; el form nunca lo lleva.
- Acción dedicada con `accept` de 3 campos; sin `admin`, `user_id`, rol,
  ni `consolidation_stage_id` (se fija en el server a la primera etapa).
- Honeypot oculto + rate-limit por IP en el controller (`PlugAttack` o
  contador en ETS).
- Token revocable y rotable; largo suficiente (16 bytes base64url).
- Sin enumerar: token inválido y token de grupo archivado devuelven la
  misma página neutra.
- Pasar `mix security_check` / revisión antes del merge.

---

## 9. Abierto

- Plantillas de WhatsApp configurables por `Organization` (recurso
  `MessageTemplate` o JSONB en settings).
- `Activity` con objetivo `Household` ("visitar a la familia" como una
  sola tarea).
- Etapas de consolidación con semántica (`counts_as_integrated?`) para
  métricas de embudo — hoy solo `position` + `active?`.
- Notificaciones push / WhatsApp salientes reales (Business API) — hoy
  solo enlaces `wa.me` y email.
- Auto-registro a nivel `Organization` (un solo enlace) además del
  per-grupo.
- `ash_paper_trail` en `ConsolidationStage` / `Household`.
