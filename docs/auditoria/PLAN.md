# Plan de la auditoría (ponytail-audit, 2026-10-29)

Cómo retomarlo en otro chat: pide «sigue el plan de `docs/auditoria/PLAN.md`,
empieza por la tanda 2». Todo lo necesario está aquí.

## Estado

| Tanda | Qué | Estado |
|---|---|---|
| 1 | Ingreso solo por invitación | **Hecha**, commit `042d11a` |
| 1b | Quitar la ruta `/register` (`router.ex`) | Hecha, commit `ba9f149` |
| 2 | Campos de contacto y token de alta pública | **Hecha** (field_policies + caché `managed_group_ids` en el actor; el borrador se borró) |
| 3 | Alta pública: IP real y límite de intentos | **Hecha** (IP = última entrada de `x-forwarded-for`; falta confirmar el proxy) |
| 4 | Limpieza | **Hecha** |

`config/dev.exs` ya venía modificado antes de la auditoría: no es de este plan,
déjalo fuera de los commits.

## Tanda 2 — contacto privado (diseño elegido: caché en la sesión)

**Objetivo:** que `Profile.phone`, `address`, `date_of_birth` y `Group.public_signup_token`
solo los vea: el admin, la propia persona, o quien lidera alguno de sus grupos
(subárbol, igual que `ActorManagesProfileGroups`). Hoy `Profile` y `Group` tienen
`:read` con `authorize_if always()` y sin `field_policies`.

**Borrador ya escrito:** `docs/auditoria/tanda2_draft.patch` (se aplica con
`git apply`). Trae:
- `Groups.Checks.ActorManagesProfile` y `ActorManagesGroup` (FilterCheck, por registro).
- `field_policies` en `Profile` y `Group` (con catch-all `:*`).
- `capture_live.ex`: la búsqueda por teléfono sigue siendo de toda la iglesia
  (`authorize?: false`, solo trae `id` y `name`); `shown_phone/1` oculta lo vedado
  (`%Ash.ForbiddenField{}`) o no cargado.

**Por qué no se aplicó:** el cálculo de «grupos que maneja el actor»
(`ActorManagesMembershipGroup.managed_group_ids/2`) recorre el árbol con una
consulta por nivel. Con política de campo se evalúa por cada ficha cargada: el test
«taking attendance walks the group hierarchy once per mount»
(`attendance_live_test.exs`) pasó de 2 recorridos a 106.

**Diseño elegido:** calcular los ids **una vez al montar** y guardarlos en el actor.
1. En `LiveUserAuth` (`:ensure_profile` o un hook nuevo) calcular
   `managed_group_ids` y ponerlos en `current_user.__metadata__`
   (`Ash.Resource.put_metadata/3`).
2. Un helper (p. ej. `ActorManagesMembershipGroup.managed_group_ids_for(actor)`) que
   lea el metadata y, si no está, caiga al cálculo de hoy (jobs, tests, controladores).
3. Que los dos checks nuevos usen ese helper.
4. `AttendanceLive` debe reutilizar el valor del actor en vez de recalcular, para
   que el test de «una vez por mount» siga dando 2 (un recorrido por montaje).
   Si el valor ya viene en el actor, el test puede pasar a contar 0 recorridos extra;
   ajústalo con cuidado y deja un comentario del porqué.
5. Costo aceptado: un cambio de permisos no se ve hasta recargar la página.

**Tests a escribir (nuevos):**
- Usuario sin grupos: `phone` de otra persona llega como `%Ash.ForbiddenField{}`.
- Líder: ve el teléfono de un miembro de su subárbol y no el de alguien fuera.
- La propia persona ve su teléfono; el admin ve todo.
- `Group.public_signup_token`: oculto para quien no maneja el grupo.
- Corregir `profile_test.exs:92` («any authenticated actor can create a roster-only
  profile…»): ahora el creador no ve el teléfono recién creado; recargar con
  `authorize?: false` para la aserción.

**Revisar a mano antes de dar por buena** (leen estos campos):
`profile_components.ex` (10 usos), `alerts_components.ex:359`, `admin_merge_live.ex`,
`admin_people_live.ex`, `system_health.ex` (usa teléfonos; ver si autoriza),
`capture_live.ex`, `group_dashboard_live.ex` (token, 5 usos).

## Tanda 3 — alta pública

Archivos: `endpoint.ex`, `live/signup_live.ex`, `rate_limiter.ex`.
- Producción está detrás de un proxy (`force_ssl` con `rewrite_on: [:x_forwarded_proto]`),
  pero `SignupLive` toma la IP de `peer_data`: todos comparten el límite de 5 envíos
  cada 10 minutos y, pasado el límite, ven «¡Gracias por registrarte!» sin que se
  guarde nada.
- Agregar `:x_headers` al `connect_info` del socket de LiveView y tomar la IP del
  primer valor de `x-forwarded-for` (con `peer_data` de respaldo).
- Al limitar, mostrar «Demasiados intentos, vuelve a intentar en unos minutos». El
  honeypot sigue respondiendo «gracias».
- `RateLimiter.check/3` lee y escribe en ETS sin atomicidad: moverlo a un
  `GenServer.call`.
- Tests: el sexto envío de la misma IP muestra el aviso; dos IPs distintas no se
  bloquean; el honeypot no guarda nada.
- **Pendiente de confirmar con quien despliega:** que el proxy envíe
  `x-forwarded-for` y que un cliente no pueda falsificarlo.

## Tanda 4 — limpieza

- Quitar `ash_json_api_router.ex`, el pipeline `:api` y la ruta `/api/json`
  (`domains: []`, no expone nada).
- Quitar `reset_path: "/reset"` y `reset_route` del router: no hay estrategia de
  contraseña y `/reset` responde 200 sin función.
- Escapar el correo en `send_magic_link_email.ex` (`Plug.HTML.html_escape/1`).
- Borrar `erl_crash.dump` (12 MB, ignorado por git).
- Advertencias de compilación en tests (valores por defecto sin uso, p. ej.
  `create_profile!/1` en `members_live_test.exs`).

## No revisado en la auditoría

Gran parte de `lib/sg_admin/groups` y `follow_up` (reglas de negocio), la mayoría de
los LiveViews, migraciones, JavaScript, N+1 y rendimiento real, y el despliegue
(no hay Dockerfile ni CI en el repo).

## Reglas del repo a respetar

- Formatear solo los archivos que cambias (`mix format <archivos>`), nunca `mix format`
  a secas.
- Identificadores, módulos y rutas en inglés; solo el texto de la interfaz en español.
- Suite completa antes de cada commit: `mix test` (754 tests al cierre de la tanda 1).
