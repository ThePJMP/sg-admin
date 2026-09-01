# Plan de implementación · Panel de administración

Orden pensado para que cada etapa se pueda mergear sola y deje valor visible.
Se apoya en el handoff (`README.md`) y el mockup
(`mockups/CRM Iglesia - Administración.dc.html`, sync 1 sep 2026).

Las siete pantallas de Fase 1 (`design_handoff_asistencia`) siguen con el
lenguaje anterior; el acuerdo es migrarlas después, no adaptar este panel hacia
atrás. Este panel abre en `/admin` con **Salud del sistema** como portada.

Estado del modelo hoy (verificado en el código):

- `Event` ya tiene `active?`, `tracks_attendance?`, `defines_presence?`. Sirve
  tal cual para el detalle de evento (§5) y la columna "Define presencia".
- `Profile.user_id` ya es `1:1` nullable con identidad parcial
  (`unique_user WHERE user_id IS NOT NULL`). El vínculo Persona↔Usuario (§4)
  no necesita migración de esquema.
- `AttendanceAlertSettings` embebido en `Organization` cubre umbral,
  `justified_breaks_streak?` y `window_weeks`. Falta un flag (§7).
- **No existe archivado** en `Group`, `GroupType`, `Profile`, `Title`. Ya
  tenemos `{:ash_archival, "~> 2.0"}` en deps, sin usar → Etapa 2 lo adopta.
- `AshPaperTrail` solo está en `Organization`. El registro de auditoría (§8)
  necesita extenderlo → Etapa 9.
- `absence_reason` es un enum atom en `Attendance`. Se pasa a recurso
  `AbsenceReason` con su propia config (`breaks_streak?`) → Etapa 8.

**Decisiones ya tomadas** (1 sep 2026):

- **Archivado:** `AshArchival.Resource`, sin `base_filter` (el segmento
  "Todos" necesita una read sin filtro). Answers la duda del atributo: es
  `archived_at` privado que administra la extensión.
- **Evento → un solo tipo de grupo.** Se mantiene `reporting_group_type_id`
  único; la casilla del detalle (§5) es de un tipo primario, no `many_to_many`.
- **Motivos de ausencia = recurso** `AbsenceReason`, con `breaks_streak?` como
  atributo del propio recurso (camino A).

---

## Etapa 1 · Shell de administración (§1) · sin migración

> **Estado: implementada.** `Layouts.admin/1` (sidebar de 4 grupos, cabecera con
> `back`/`back_label`/`subtitle` y slot `primary_action`). **Decisión del 1 sep:
> el panel usa el mismo lenguaje visual que `Layouts.dashboard`** (drawer +
> sidebar de 228px, `nav_item` con anillo, tarjetas `rounded-lg` +
> `border-base-300`), no el Modernist estricto de 2px del mockup. Se conserva
> toda la estructura (secciones, rutas, IA); solo cambia el aspecto. §§2–10 de
> este plan describen el layout del mockup — al implementarlas, traducir a
> tarjetas/DaisyUI en vez de reglas de 2px y radio 0.
> `/admin` → `AdminLive` (portada con 4 conteos base; la lista
> "Cosas que arreglar" llega en la Etapa 3). Secciones sin construir →
> `AdminSoonLive` (`/admin/personas`, `/admin/alertas`, `/admin/motivos`,
> `/admin/auditoria`). Estructura arranca como un solo ítem →
> `/admin/catalog` (la Etapa 4 lo parte en Eventos/Tipos/Grupos). Las 7
> LiveViews `/admin/*` existentes pasaron a `Layouts.admin`. `Layouts.dashboard`
> pierde el submenú de admin: un solo enlace "Panel de administración" → `/admin`.
> Tests en `test/sg_admin_web/live/admin_live_test.exs`.

**Archivos:** `lib/sg_admin_web/components/layouts.ex`,
`lib/sg_admin_web/live/admin_live.ex`, `admin_soon_live.ex`,
`lib/sg_admin_web/router.ex`, las 7 LiveViews `/admin/*`

1. Barra lateral fija de 248px, fondo `#eae9e9`, borde derecho 2px. Cuatro
   grupos con encabezados de 10px en versalitas:

   | Grupo | Secciones (ruta) |
   | --- | --- |
   | Estructura | Eventos `/admin/eventos` · Tipos de grupo `/admin/tipos` · Grupos y líderes `/admin/grupos` |
   | Personas | Personas `/admin/personas` · Usuarios y roles `/admin/usuarios` |
   | Reglas | Configuración de alertas `/admin/alertas` · Motivos de ausencia `/admin/motivos` |
   | Sistema | Salud del sistema `/admin` · Registro de auditoría `/admin/auditoria` |

2. Ítem activo: barra de acento 3px pegada al borde izquierdo + etiqueta peso
   700. Pastilla roja de conteo en los ítems con pendientes (se alimenta en la
   Etapa 3). Al pie, identidad del admin conectado.
3. Cabecera del área principal: regla de 2px, título 32px peso 800, bajada de
   14px, acción primaria roja a la derecha, enlace de retorno en versalitas
   sobre el título en las páginas de detalle. Un component function
   `admin_page` con slots `:primary_action` y attr `:back`.
4. Consolidar las rutas `/admin/*` sueltas de hoy (`users`, `catalog`,
   `group-types`, `titles`, `person-preview-settings`) bajo este shell y el
   mismo `ash_authentication_live_session :admin_routes`. Nada de la nav vieja
   en `Layouts.dashboard` para admins: se reemplaza por un enlace único
   "Administración" → `/admin`.

**Aceptación:** entrar a `/admin` sin ser admin redirige; siendo admin, las
ocho secciones navegan dentro del mismo shell; el detalle de evento muestra
"← Eventos"; la cabecera y la barra lateral son idénticas en todas.

---

## Etapa 2 · Archivado transversal con AshArchival · **migración**

> **Estado: implementada por completo (2a + 2b + 2c).**
>
> **2a** (migración `20260901152256_add_archival_to_structure`) — `GroupType`,
> `Title`, `Group`: `AshArchival.Resource` sin `base_filter`; reads excluidas
> `all_including_archived` (segmento "Todos") y `archived`; acciones
> `unarchive` (con `atomic_upgrade_with :archived`) y `delete_permanently`
> (excluida de `exclude_destroy_actions`). Identidades `unique_name_per_organization`
> de `GroupType`/`Title` con `where: is_nil(archived_at)` +
> `identity_wheres_to_sql`. `Group` archiva su subárbol
> (`archive_related [:children]`) porque el `on_delete: :nilify` del FK ya no
> dispara con soft-destroy.
>
> **2b** (migración `20260901152914_retire_event_active_flag`) — `Event`:
> `AshArchival.Resource`; **`active?` eliminado** (columna migrada:
> `active? = false` → `archived_at = now()`). Barridos: trigger AshOban
> (`is_nil(archived_at)`), `SinglePresenceEvent`, `AncestorSharedEventByType`,
> `SupervisedEvents`, y los `filter: [..., active?: true]` de
> `NetworkAttendancePanel` / `AttendanceAlerts` / `PersonAttendance` /
> `AttendanceLive` (ahora la read por defecto ya excluye archivados). El
> toggle Activar/Desactivar de `AdminCatalogLive` pasó a "Archivar".
> `:unarchive` revalida `SinglePresenceEvent`.
>
> Interfaces `unarchive_*` / `delete_*_permanently` en `groups.ex`. `destroy_*`
> existentes ahora archivan. Tests: `archival_test.exs`,
> `event_archival_test.exs`, más los tests de catálogo/evento/ancestor
> actualizados.
> **TODO 2b-bis:** `archive_related [:memberships]` en `Group` cuando
> `Membership` sea archival.
>
> **2c** (migración `20260901154722_suspend_and_archive_profiles`) — `Profile`
> adopta AshArchival (`unique_user` con `where: is_nil(archived_at)`, libera el
> `user_id` al archivar). `destroy :destroy` y `update :unarchive` corren
> `Accounts.Changes.SetLinkedUserSuspended` (`suspended?: true`/`false`):
> pone/quita `User.suspended?` (atributo nuevo) y, al suspender, revoca todos
> los tokens vía la acción genérica `log_out_everywhere` que ya trae el add-on
> `log_out_everywhere` de `User` (activo desde antes por `apply_on_password_change?`).
> `SgAdminWeb.LiveUserAuth.on_mount(:ensure_not_suspended)` — nuevo, después de
> `:live_user_required` en `:authenticated_routes` y `:admin_routes` — manda a
> `/sign-out` a quien tenga `suspended?: true`; cubre tanto la recarga de
> página (el token ya revocado tumba la sesión ahí) como un socket de LiveView
> ya conectado que navega a otra vista. `unarchive_profile` (solo admin, sin
> policy propia más allá del bypass) restaura.
> Tests: `profile_archival_test.exs`, `live_user_auth_test.exs`.

**Archivos:** `lib/sg_admin/groups/group.ex`, `group_type.ex`, `title.ex`,
`event.ex`, `lib/sg_admin/accounts/profile.ex`, `.formatter.exs` + migraciones

1. `use Ash.Resource, extensions: [..., AshArchival.Resource]` en cada recurso.
   La extensión agrega `archived_at :utc_datetime_usec` privado, vuelve `soft?`
   los `destroy` (pasan a sellar `archived_at`) y filtra cada acción por
   `is_nil(archived_at)`. Migración: columna nueva por tabla.
2. **Sin `base_filter`** — el segmento "Todos" (§3) necesita leer archivados.
   En cada recurso:

   ```elixir
   archive do
     exclude_read_actions [:all_including_archived]
   end

   actions do
     read :all_including_archived   # sin filtro; la usa el segmento "Todos"
     read :archived, do: filter expr(not is_nil(archived_at))
     update :unarchive do
       change set_attribute(:archived_at, nil)
       atomic_upgrade_with :archived
     end
   end
   ```

3. **Borrado definitivo** (§9): `destroy :delete_permanently` en
   `exclude_destroy_actions`, que sí borra de verdad. Solo se expone desde la
   zona destructiva de una página de detalle (Etapa 10).
4. `archive_related` donde archivar en cascada tenga sentido (p. ej. archivar
   un `Group` archiva sus `Membership`), con `archive_related_authorize? false`.
5. **`Event` entra a AshArchival y `active?` se retira** (decisión tomada — el
   diseño solo tiene Activo / Archivado). Migración:
   `UPDATE events SET archived_at = now() WHERE active? = false`, luego drop de
   la columna. Barrer los ~8 sitios que filtran `active?: true` y quitar ese
   clause (la read por defecto ya excluye archivados):
   `network_attendance_panel`, `attendance_alerts`, `person_attendance`,
   `attendance_live`, `queries/ancestor_shared_event_by_type`,
   `helpers/supervised_events`, el trigger de AshOban en `event.ex`,
   `validations/single_presence_event`. El toggle Activar/Desactivar de
   `AdminCatalogLive` pasa a Archivar/Desarchivar.
6. Archivar una `Profile` con `user_id` **suspende el acceso** en la misma
   transacción: flag `suspended?` en `User` que leen las policies + revocar
   tokens de sesión; desarchivar lo revierte. Sin credencial huérfana (§4).

**Ojo con las identidades:** sin `base_filter`, los índices únicos siguen
aplicando a filas archivadas (`Group.name`, `GroupType.name`,
`Profile.unique_user`). Revisar cada identidad: las que deban ignorar
archivados necesitan `where: expr(is_nil(archived_at))`.

**Archivos:** `group.ex`, `group_type.ex`, `title.ex`, `event.ex`,
`accounts/profile.ex`, `accounts/user.ex`, los 8 sitios del punto 5,
`.formatter.exs` + migraciones.

**Aceptación:** archivar "Discipulado Sábado" lo saca de `/admin/grupos` con
filtro Activos y de los promedios del Panel de red, pero sigue visible en
"Todos" y su historial intacto; `delete_permanently` sobre un evento de prueba
lo borra de la base; archivar una persona con usuario deja ese usuario sin
poder iniciar sesión y desarchivarla lo restaura; ningún panel filtra ya por
`active?`.

---

## Etapa 3 · Salud del sistema (§2) · sin migración

> **Estado: implementada** (antes que la Etapa 2 — no dependía de archivado y
> daba valor visible ya). `SgAdmin.Groups.SystemHealth.report/1` (módulo de
> agregación, no recurso) devuelve `%{stats, issues, badges}`. `AdminBadgesHook`
> (`on_mount` en `:admin_routes`) lo corre una vez por carga y lo deja en
> `@admin_health`, así el sidebar pinta las pastillas rojas en todas las
> pantallas y `AdminLive` arma la lista sin un segundo pase. Cinco checks:
> grupo sin líder, tipo sin eventos, fichas con el mismo teléfono, usuario sin
> ficha, persona sin grupo (admins exentos de este último). El check 4 del
> mockup ("invitado que nunca entró") queda pendiente: `User` no registra
> `last_sign_in_at`. Cuarta métrica "Registro esta semana" = grupos con
> `Meeting` esta semana / grupos cuyo tipo reporta un evento con seguimiento.
> Tests: `test/sg_admin/groups/system_health_test.exs`.
> **Al llegar la Etapa 2**, añadir `is_nil(archived_at)` a las lecturas de
> `SystemHealth`.

**Archivos:** `lib/sg_admin/groups/system_health.ex`,
`lib/sg_admin_web/live/admin_live.ex`, `admin_badges_hook.ex`,
`lib/sg_admin_web/components/layouts.ex` (attr `badges` + pastilla en `nav_item`)

1. Cuatro métricas en rejilla de 4 columnas dentro de marco 2px, líneas de 1px
   por `gap` sobre `#d7d3d3` (nunca `border-right`): Personas, Grupos, Eventos,
   Registro esta semana (`8/11`). Número 34px peso 800.
2. Lista **Cosas que arreglar**, cuadro de 8px rojo (bloquea una medición) o
   gris (higiene), título + detalle de una línea + botón de contorno a la
   sección que lo arregla. Las seis comprobaciones:

   | # | Check | Consulta | Lleva a |
   | --- | --- | --- | --- |
   | 1 | Grupo sin líder | `Group` activo sin membresía líder | `/admin/grupos` |
   | 2 | Tipo sin eventos | `GroupType` activo sin `Event` que lo reporte | `/admin/tipos` |
   | 3 | Fichas que parecen duplicadas | mismo `phone` normalizado o nombre casi igual entre dos `Profile` activos | fusión (§6) |
   | 4 | Usuario invitado que nunca entró + grupo sin registro | `User` sin `last_sign_in_at` y su grupo sin `Meeting` reciente | `/admin/usuarios` |
   | 5 | Usuarios sin ficha | `User` sin `Profile` | `/admin/usuarios` |
   | 6 | Persona sin grupo | `Profile` activo sin membresía activa | `/admin/personas` |

3. Orden fijo por gravedad (rojas primero), no por fecha.
4. Estos conteos alimentan las pastillas de la barra lateral de la Etapa 1
   (Personas: nº de duplicados sin resolver; Salud: nº de incidencias).

**Aceptación:** con un grupo sin líder y dos fichas con el mismo teléfono, la
portada de `/admin` muestra esas dos filas con cuadro rojo y la barra lateral
marca "Salud 2" y "Personas 1"; resolver el duplicado baja ambos conteos.

---

## Etapa 4 · Armazón de tablas: Eventos, Tipos, Grupos (§3) · sin migración

> **Estado: implementada**, con el mismo cambio de lenguaje visual que la
> Etapa 1: tarjetas `rounded-lg border-base-300` en vez del marco de 2px, y el
> toolbar de búsqueda/segmento reutiliza el de `PersonasLive` en vez de un
> componente nuevo. Componentes compartidos en `AdminComponents`
> (`admin_toolbar`, `admin_pill` con las 3 variantes, `admin_row_actions`),
> importados globalmente. Tres LiveViews nuevas: `AdminEventsLive`,
> `AdminGroupTypesTableLive`, `AdminGroupsLive`, reemplazando el ítem puente
> "Eventos, tipos y grupos" de la Etapa 1 por los tres ítems reales del nav.
>
> **Desviaciones deliberadas:**
> - Columna "Tipos que lo reportan" → **"Tipo que lo reporta"** (singular):
>   consistente con la decisión de la Etapa 5 (un evento, un solo tipo de
>   grupo reportador).
> - "Red" = ancestro raíz del grupo (recorre `parent_id`), no un campo
>   dedicado — el modelo no tiene uno (README §11).
> - **"Abrir"** es un puente: Eventos y Grupos van a su nodo en
>   `AdminCatalogLive`; Tipos va a `AdminGroupTypesLive`
>   (`/admin/group-types/:organization_id`). La Etapa 5 le da a Eventos su
>   propia página con el aside "Alcance resultante"; hasta entonces estas
>   pantallas viejas siguen siendo donde se edita de verdad.
> - Como la Etapa 12 (formularios de alta) sigue pendiente de diseño, el botón
>   primario no dice "Nuevo X" y flashea un placeholder — enlaza donde hoy
>   *sí* se puede crear: "Crear en el catálogo" (Eventos, Grupos) o "Nuevo
>   tipo" → `AdminGroupTypesLive`, que ya tiene su formulario.
>
> Archivar/Restaurar usa las acciones reales de la Etapa 2
> (`destroy_*`/`unarchive_*`); tests en `admin_events_live_test.exs`,
> `admin_group_types_table_live_test.exs`, `admin_groups_live_test.exs`.
> **Bug de la Etapa 2 encontrado y corregido aquí:** `Group.unarchive` y
> `Event.unarchive` no tenían `require_atomic? false`, y sus validaciones
> (`GroupTypeAllowedUnderParent`, `SinglePresenceEvent`) requieren leer de la
> base — sin ese flag, Ash lanzaba `Framework Error` al restaurar. Solo se
> manifestaba al ejercer el botón "Restaurar" de verdad, por eso los tests de
> la Etapa 2 no lo habían atrapado.

**Archivos:** `lib/sg_admin_web/live/admin_events_live.ex`,
`admin_group_types_table_live.ex`, `admin_groups_live.ex`,
`admin_group_live.ex`, `lib/sg_admin_web/components/admin_components.ex`

### Etapa 4b · Detalle de grupo (§ "Detalle de grupo" del handoff, sync
tardío) — **implementada**

`AdminGroupLive` en `/admin/grupos/:id`; "Abrir" de la tabla de grupos apunta
aquí (ya no al catálogo). Cabecera con "← Grupos y líderes" y acción primaria
"Guardar grupo". Columna izquierda: formulario Nombre / Tipo de grupo / **Red**
(el `parent_id` — se agregó `:parent_id` al `accept` de `Group.update`; la
validación `GroupTypeAllowedUnderParent` lo cubre), tarjeta de **Líder** con
"Cambiar líder" (promueve una membresía a `:leader` y degrada las demás), y
tabla **Personas del grupo** (Nombre + alta · Acceso como pastilla de rol ·
Última asist. — se calcula del `Attendance` con `status in [:present,
:justified]` de los `Meeting` del grupo, pastilla roja si >21 días o nunca ·
Abrir → `/profiles/:id` · Sacar → `active: false`). "Añadir persona" acepta una
ficha existente o un nombre nuevo (`create_roster_member`). Aside: **Eventos
que reporta** (del tipo, con enlace "Editar tipo X"), **Registro**
(`N/6` semanas con `Meeting`, personas activas, en riesgo hoy vía
`AttendanceAlerts.for_groups/1`), y **Zona destructiva** (Archivar →
`destroy_group`; Borrar definitivamente → `delete_group_permanently` — el
diálogo con confirmación escrita llega en la Etapa 10, por ahora `data-confirm`).
Tests: `admin_group_live_test.exs`.

1. Barra de herramientas: búsqueda con borde 2px (máx 340px), segmentado
   Activos / Todos (Activos por defecto), conteo `N de M registros` a la
   derecha.
2. Tabla: marco 2px, encabezado `#eae9e9` con regla inferior 2px, celdas de
   cabecera 11px versalitas `#605d5d`, filas 14px separadas 1px `#d7d3d3`,
   hover `#f8f4f4`. Primera columna peso 600.
3. **Solo tres tratamientos de celda:** texto plano, pastilla de contorno gris
   (catálogo: cadencia, tipo, sí/no), pastilla de alerta `#ffe0d9` borde
   acento (Sin líder, Sin eventos asignados, Duplicado, Nunca, Sin ficha).
   Un helper `admin_cell/1` con esas tres variantes y nada más.
4. Acciones por fila `Abrir` / `Archivar`, subrayadas, a la derecha. Nota al
   pie de tabla cuando hay una regla que la tabla no explica sola.

Columnas:

| Sección | Columnas |
| --- | --- |
| Eventos | Evento · Cadencia · Define presencia · Tipos que lo reportan · Grupos · Estado |
| Tipos de grupo | Tipo · Eventos que reporta · Grupos · Estado |
| Grupos y líderes | Grupo · Líder · Tipo · Red · Personas · Estado |

"Cadencia" se deriva de `is_recurring?` + `weekday`/`date`. "Red" viene del
campo de red del grupo (hoy es un atributo del grupo, no un recurso).

**Aceptación:** `/admin/tipos` lista los tipos con "Sin eventos asignados" como
pastilla de alerta en Liderazgo; buscar "norte" filtra grupos por nombre y por
red; el segmentado Todos suma los archivados y actualiza el conteo.

Reemplaza las partes correspondientes de `AdminCatalogLive` y
`AdminGroupTypesLive`; esas LiveViews se retiran cuando sus funciones queden
cubiertas por Etapas 4–8.

---

## Etapa 5 · Detalle de evento (§5) · sin migración

**Archivos:** `lib/sg_admin_web/live/admin/event_live.ex` nuevo

1. Rejilla de dos columnas que colapsa a una bajo 340px. Izquierda: Nombre y
   Cadencia lado a lado; en marco 2px la casilla **Este evento define
   presencia** con su explicación (cuenta para porcentajes del Panel de red y
   para las rachas que disparan alertas; desactivar para lo que se registra
   pero no mide compromiso, como un retiro anual).
2. **Tipo de grupo que lo reporta.** Decisión tomada: un solo tipo. El modelo
   mantiene `reporting_group_type_id` único. El bloque de casillas del mockup
   se implementa como selección **única** (radios visuales con el estilo de
   casilla del DS), no `many_to_many`. La lista muestra el nº de grupos de cada
   tipo para dimensionar la elección.

   > **Nota abierta — cobertura de miembros sin líder.** Con un solo tipo por
   > evento, ¿quién marca a una persona de una célula sin mentor en el "Culto
   > dominical"? En el modelo actual lo cubre el líder de red marcando en
   > nombre del grupo (asistencia Etapa 2, "marcando en nombre de X"), y las
   > personas "Sin grupo" simplemente no cuentan hasta que se les asigna uno
   > — que es justo por lo que Salud del sistema (§2) lo marca como incidencia.
   > Si esto no basta, el cambio de modelo (evento con roster propio de
   > organización, no derivado del grupo) es grande y va en su propio handoff,
   > no aquí.
3. Aside **Alcance resultante**: nº grande de grupos que reportarán el evento,
   recalculado en vivo al cambiar el tipo, con una frase que cambia según el
   flag de presencia. Al pie, la zona destructiva (Etapa 10).
4. Casillas: cuadros de 20–22px, borde 2px, cuadro de acento 10–12px dentro
   cuando están activas. Sin `<input type=checkbox>` nativo, sin radios, sin
   switches.
5. La validación de "a lo sumo un evento activo con `defines_presence?` por
   `reporting_group_type_id`" ya está en `design_handoff_asistencia` Etapa 4;
   aquí solo se refleja el error en la interfaz.
6. **`Event.active?` se retira.** Decisión tomada: el diseño solo tiene dos
   estados (Activo / Archivado); no hay "pausado". Al adoptar AshArchival en
   `Event` (Etapa 2), `active?` queda redundante. Migración:
   `UPDATE events SET archived_at = now() WHERE active? = false`, luego se
   elimina la columna. Hay que barrer ~8 sitios que filtran `active?: true`
   (`network_attendance_panel`, `attendance_alerts`, `person_attendance`,
   `attendance_live`, `ancestor_shared_event_by_type`, `supervised_events`, el
   trigger de AshOban, `single_presence_event`) y quitar ese clause — la read
   por defecto ya excluye archivados. El toggle Activar/Desactivar del catálogo
   pasa a ser Archivar/Desarchivar. **Este barrido va en la Etapa 2**, no aquí.

**Aceptación:** abrir "Culto dominical", cambiar el tipo reportador y ver el
número del aside cambiar en vivo; desmarcar "define presencia" cambia la frase
del aside; archivar el evento lo saca del selector del Panel de red; guardar
deja rastro para la Etapa 9.

---

## Etapa 6 · Personas, Usuarios y el vínculo (§3 · §4) · sin migración

**Archivos:** `lib/sg_admin_web/live/admin/people_live.ex`,
`users_live.ex` nuevos (reemplazan `AdminUsersLive`/`AdminUserLive`)

Tablas:

| Sección | Columnas |
| --- | --- |
| Personas | Nombre · Grupo · Red · Última asistencia · Acceso · Estado |
| Usuarios y roles | Usuario · Correo · Rol · Alcance · Persona vinculada · Último acceso |

- **Acceso** (Personas): `Sin acceso` en texto plano sin connotación de error
  cuando no hay `user_id`; el rol como pastilla (`Líder de grupo`, `Líder de
  red`, `Administrador`) cuando lo hay. El rol sale de `ProfileTitle` /
  membresías de liderazgo + `Profile.admin`.
- **Persona vinculada** (Usuarios): `Sin ficha de persona` como pastilla de
  alerta cuando `Profile` no existe para ese `User`; nota al pie con la
  consecuencia (puede administrar, no aparece en listas de asistencia ni recibe
  alertas sobre sí mismo). Correcto para un admin técnico, error para un líder.
- **Último acceso** `Nunca` como pastilla de alerta.
- **Invitar usuario**: el formulario ofrece **buscar una ficha existente antes
  que crear una nueva**. Crear usuario y persona por separado es la vía de la
  mitad de los duplicados.

**Aceptación:** un `User` sin `Profile` aparece con "Sin ficha de persona" en
rojo y la nota al pie visible; invitar a "marcela@…" ofrece primero la ficha
"Marcela Ruiz" ya existente; la columna Acceso de esa persona pasa a "Líder de
grupo".

---

## Etapa 7 · Configuración de alertas (§7) · **migración menor**

**Archivos:** `lib/sg_admin/groups/attendance_alert_settings.ex` + migración,
`lib/sg_admin_web/live/admin/alerts_config_live.ex` nuevo

```elixir
attribute :watch_newcomers?, :boolean, default: false
```

- Segmentado 2 / 3 / 4 ausencias seguidas. Contenedor
  `width:fit-content;max-width:100%` con `flex-wrap` (con `max-content` se
  desborda de la columna).
- **Dos conmutadores, no tres** (desviación consciente del mockup): avisar al
  líder de red cuando un grupo lleva `window_weeks` sin registrar (el campo ya
  existe, falta exponer el switch); `watch_newcomers?` (vigilar aparte a los
  recién llegados: marca a quien falta dos veces en sus primeros dos meses).
- **`justified_breaks_streak?` se retira.** Decisión tomada: ahora cada motivo
  trae su propio `breaks_streak?` (Etapa 8), así que el switch global es
  redundante — su detalle en el mockup ("alguien que avisa que estará de viaje
  no aparece como riesgo al volver") es exactamente lo que decide el flag por
  motivo. Migración: al crear los `AbsenceReason` de cada organización, sembrar
  su `breaks_streak?` con el valor que tenía `justified_breaks_streak?` en esa
  organización (default `true`), luego quitar el campo del embed.
- Aside: **cuántas personas quedarían en riesgo hoy** con la regla activa,
  recalculado al mover el umbral vía `AttendanceAlerts` sobre todos los grupos.
- Conmutadores como cuadros 2px con acento interior, igual que §5.

Esta etapa **depende de la Etapa 8** (necesita `AbsenceReason.breaks_streak?`
en su lugar antes de retirar el flag global). Si se aborda antes, se deja el
switch como estaba y se limpia en la 8.

**Aceptación:** mover el umbral de 3 a 2 sube el número del aside en vivo;
guardar persiste en el JSONB de `Organization` y el motor de alertas
(`AttendanceAlerts`) usa el valor nuevo sin reiniciar; ya no hay switch de
"ausencia justificada" en esta pantalla.

---

## Etapa 8 · Motivos de ausencia como recurso · **migración**

Hoy `absence_reason` es un enum atom (`:illness`, `:travel`, …) en `Attendance`
más `absence_reason_note`. Se convierte en recurso con su config encima.

**Archivos nuevos:** `lib/sg_admin/groups/absence_reason.ex`;
`lib/sg_admin/groups/attendance.ex` + migración;
`lib/sg_admin/groups/attendance_alerts.ex`, `attendance_thresholds.ex` (leer el
flag del recurso en vez de la constante);
`lib/sg_admin_web/live/admin/absence_reasons_live.ex`

```elixir
# AbsenceReason
attribute :name, :string                       # "Enfermedad"
attribute :breaks_streak?, :boolean, default: true   # "corta la racha"
belongs_to :organization, SgAdmin.Groups.Organization
# + AshArchival (Etapa 2)
```

1. `Attendance.absence_reason` (atom) → `absence_reason_id` (`belongs_to`).
   `absence_reason_note` se mantiene.
2. Migración de datos: crear una fila `AbsenceReason` por átomo existente por
   organización (Enfermedad, Viaje, Trabajo, Servicio en otro ministerio,
   Otro), con `breaks_streak?` según la semántica actual, y reapuntar las
   `Attendance`.
3. El bottom sheet de motivo de la captura (asistencia Etapa 1) pasa a leer la
   lista de `AbsenceReason` activos de la organización.
4. `AttendanceAlerts`: la racha se corta según `reason.breaks_streak?` de la
   fila. **`justified_breaks_streak?` global se retira** (Etapa 7): al migrar,
   se siembra el `breaks_streak?` de cada motivo con el valor que tenía ese
   flag en la organización.
5. **Estado `:justified`.** Hoy la captura pone `status: :justified` en cuanto
   se elige cualquier motivo. Se mantiene ese significado ("ausente con motivo
   declarado"); la lógica de racha ya **no** mira `status`, mira
   `reason.breaks_streak?`. Un motivo con `breaks_streak?: false` (p. ej.
   "Trabajo") deja `status: :justified` pero **sí** suma a la racha.
6. Tabla (§3): Motivo · Efecto sobre la racha · Usos este mes · Estado.
   "Usos este mes" = `count` de `Attendance` con ese motivo en el mes en curso.

**Coordinación:** no bloquea ni es bloqueada por la Etapa 8 de
`design_handoff_asistencia` (Actividades/CRM), pero ambas tocan `Attendance` y
el flujo de captura — hacer la que se aborde primero consciente de la otra.

**Aceptación:** crear el motivo "Cuarentena" con "corta la racha"; marcar una
ausencia con ese motivo interrumpe la racha en el Panel de red; archivar
"Trabajo" lo saca del bottom sheet pero las ausencias históricas con ese motivo
siguen mostrándolo; "Usos este mes" cuadra con un `SELECT count`.

---

## Etapa 9 · Registro de auditoría (§8) · **migración**

**Archivos:** `AshPaperTrail.Resource` en `Event`, `Group`, `GroupType`,
`Profile`, `Membership`, `Title`, `ProfileTitle` + migraciones de tablas
`*_versions`; `lib/sg_admin_web/live/admin/audit_live.ex` nuevo

1. Extender `paper_trail` (ya en el dominio y en `Organization`) al resto de
   recursos que el admin edita, con `store_action_name? true` y
   `change_tracking_mode :changes_only`.
2. Pantalla: tres columnas — cuándo (150px, cifras tabulares), quién (170px,
   peso 600), qué (acción peso 700 + objeto en gris + cambio concreto debajo
   en monoespaciada, `define_presence: false → true`). Lectura combinada de
   todas las tablas `*_versions` ordenada por fecha.
3. Sin filtros, sin paginación, sin edición en esta versión. No se purga desde
   aquí. El "quién" sale del actor que `AshPaperTrail` sella en cada versión
   (requiere que las acciones admin corran con `actor:`).
4. Prop `mostrarAuditoria` → opción de configuración que retira la sección de
   la nav.

**Aceptación:** cambiar "define presencia" de un evento genera una fila
"Daniel Ochoa · Actualizó · Evento · Culto dominical" con
`defines_presence?: false → true` en monoespaciada; archivar un grupo aparece
como `archived_at: null → 2026-09-01…`.

---

## Etapa 10 · Acciones destructivas y diálogos (§9) · sin migración

**Archivos:** `lib/sg_admin_web/components/admin_dialog.ex` nuevo, aplicado en
todas las tablas y páginas de detalle

- **Archivar** es un clic. Diálogo con la consecuencia real (sale de listas
  activas, deja de contar en promedios, el historial permanece, se restaura) y
  botón rojo de confirmación. Sin escribir nada.
- **Borrar definitivamente** solo en la zona destructiva de una página de
  detalle, borde de acento, texto `#ae1800`. Exige escribir el nombre exacto;
  hasta entonces el botón se muestra **inerte en gris `#d7d3d3`**, no
  deshabilitado con opacidad. El cuerpo dice qué se pierde en números
  concretos ("el evento y sus 1.284 registros de asistencia").
- La fusión pide escribir `FUSIONAR`.
- Diálogo: panel 2px sobre velo `rgba(32,30,29,.55)`, máx 520px. Toast oscuro
  centrado abajo 2,6 s tras confirmar.
- Prop `permitirBorrado` → opción de configuración que oculta el borrado
  definitivo en las páginas de detalle.

**Aceptación:** el botón "Borrar definitivamente" de un evento no responde
hasta escribir su nombre exacto; con `permitirBorrado` desactivado ese botón no
se renderiza; archivar desde una fila muestra el toast y refresca la tabla.

---

## Etapa 11 · Fusión de duplicados (§6) · **migración**

**Archivos:** `lib/sg_admin/accounts/profile.ex` (acción `merge_into`) +
`lib/sg_admin_web/live/admin/merge_live.ex` nuevo

1. Acción `merge_into` en `Profile`: reasigna `Attendance`, `Membership`,
   `ProfileNote`/actividades y `ProfileTitle` de la ficha origen a la de
   destino, resuelve colisiones de membresía, y archiva la origen con su
   rastro intacto. Transacción única, con rastro en el paper trail (Etapa 9).
2. **Caso simple solamente** (ninguna de las dos tiene `user_id`). Si ambas
   tienen usuario, el mockup no lo cubre: bloquear con un aviso y dejar el paso
   de resolución de credencial para más adelante.
3. Pantalla: aviso arriba; las dos fichas lado a lado en celdas separadas por
   líneas de 2px, mismos cinco datos en el mismo orden (Grupo, Teléfono, Alta,
   Registros, Última asistencia, Acceso) para que la diferencia salte por
   posición. La elegida lleva pastilla roja `Conservar`. Acción primaria que
   nombra el resultado (`Fusionar en Sofía Martínez`) y junto a ella la salida
   honesta `No son la misma persona`.
4. Se llega desde Personas (fila `Duplicado`) y desde Salud (check 3).

**Aceptación:** fusionar dos fichas de "Sofía Martínez" deja una sola con las
49 asistencias combinadas, la otra archivada, y una fila de auditoría de la
operación; intentar fusionar dos fichas que ambas tienen usuario muestra el
aviso de bloqueo.

---

## Etapa 12 · Formularios de alta (§3, pendiente de diseño)

Tipos, Grupos, Personas, Usuarios y Motivos no tienen formulario de alta
diseñado; hoy el botón primario de esas secciones no abre nada.

**Decisión pendiente:** si todos van a página propia como Eventos, o si algunos
caben en un panel lateral. No implementar hasta tener mockup. Mientras tanto el
botón primario muestra el toast "Formulario de alta pendiente de diseño" (como
el propio mockup).

---

## Decisiones pendientes (bloquean etapas concretas)

1. **Formularios de alta** (Etapa 12): página propia vs panel lateral —
   necesita mockup del diseñador.

## Decisiones tomadas (1 sep 2026)

- **Archivado:** `AshArchival.Resource` sin `base_filter`; atributo
  `archived_at` que administra la extensión; `destroy` normal = archivar,
  `delete_permanently` excluido = borrado real (Etapa 2).
- **Evento → un solo tipo de grupo** reportando; la casilla del detalle es
  selección única, no `many_to_many` (Etapa 5).
- **`Event.active?` se retira**: el diseño solo tiene Activo / Archivado, no
  "pausado". Migra a `archived_at`, se barren los ~8 filtros `active?: true`
  (Etapa 2).
- **Suspensión de acceso**: al archivar una `Profile` con usuario, flag
  `suspended?` en `User` (leído por las policies) + revocar tokens de sesión;
  desarchivar lo revierte (Etapa 2).
- **`justified_breaks_streak?` global se retira**: lo reemplaza
  `AbsenceReason.breaks_streak?` por motivo; al migrar se siembra con el valor
  que tenía el flag por organización. La pantalla de alertas baja a 2
  conmutadores (Etapas 7 y 8).
- **Motivos de ausencia = recurso `AbsenceReason`** con `breaks_streak?` propio;
  `Attendance.absence_reason` (atom) → `absence_reason_id` (Etapa 8).

## Fuera de alcance

Métricas de asistencia (viven en el Panel de red), redes como sección propia
(hoy la red es un campo del grupo), importación masiva, branding y facturación.
